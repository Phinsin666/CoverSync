import Foundation

/// Cooperative pause/resume gate for Swift Concurrency batch tasks.
public actor PauseGate {
    private var isPaused = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func pause() {
        isPaused = true
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        let toResume = waiters
        waiters.removeAll()
        for continuation in toResume {
            continuation.resume()
        }
    }

    public func waitIfPaused() async {
        guard isPaused else { return }
        await withCheckedContinuation { continuation in
            if !isPaused {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }
}

/// Runs concurrent matching and ID3 tag writing across a list of tracks with pause/resume support.
public final class BatchProcessor: @unchecked Sendable {
    public let pauseGate = PauseGate()
    private let searchEngine = CoverSearchEngine()
    private let id3Handler = ID3TagHandler()

    public init() {}

    /// Concurrently matches covers for the given tracks with bounded concurrency.
    public func matchTracks(
        _ tracks: [AudioTrack],
        config: AppConfiguration,
        onTrackStarted: @escaping @Sendable (UUID) async -> Void,
        onTrackFinished: @escaping @Sendable (UUID, MatchResult) async -> Void
    ) async {
        let maxConcurrency = max(1, min(config.maxConcurrency, 8))
        await withTaskGroup(of: Void.self) { group in
            var iterator = tracks.makeIterator()

            for _ in 0..<maxConcurrency {
                guard let track = iterator.next() else { break }
                group.addTask { [self] in
                    await self.processSingleMatch(
                        track: track,
                        config: config,
                        onTrackStarted: onTrackStarted,
                        onTrackFinished: onTrackFinished
                    )
                }
            }

            while await group.next() != nil {
                if Task.isCancelled { break }
                await pauseGate.waitIfPaused()
                if let nextTrack = iterator.next() {
                    group.addTask { [self] in
                        await self.processSingleMatch(
                            track: nextTrack,
                            config: config,
                            onTrackStarted: onTrackStarted,
                            onTrackFinished: onTrackFinished
                        )
                    }
                }
            }
        }
    }

    private func processSingleMatch(
        track: AudioTrack,
        config: AppConfiguration,
        onTrackStarted: @escaping @Sendable (UUID) async -> Void,
        onTrackFinished: @escaping @Sendable (UUID, MatchResult) async -> Void
    ) async {
        await pauseGate.waitIfPaused()
        if Task.isCancelled { return }
        await onTrackStarted(track.id)
        let result = await searchEngine.findBestCover(for: track, config: config)
        await onTrackFinished(track.id, result)
    }

    /// Concurrently writes matched covers into MP3 ID3 tags.
    public func applyCovers(
        _ tracks: [AudioTrack],
        config: AppConfiguration,
        onTrackStarted: @escaping @Sendable (UUID) async -> Void,
        onTrackApplied: @escaping @Sendable (UUID, Result<Data, Error>) async -> Void
    ) async {
        let maxConcurrency = max(1, min(config.maxConcurrency, 4))
        await withTaskGroup(of: Void.self) { group in
            var iterator = tracks.makeIterator()

            for _ in 0..<maxConcurrency {
                guard let track = iterator.next() else { break }
                group.addTask { [self] in
                    await self.applySingle(
                        track: track,
                        config: config,
                        onTrackStarted: onTrackStarted,
                        onTrackApplied: onTrackApplied
                    )
                }
            }

            while await group.next() != nil {
                if Task.isCancelled { break }
                await pauseGate.waitIfPaused()
                if let nextTrack = iterator.next() {
                    group.addTask { [self] in
                        await self.applySingle(
                            track: nextTrack,
                            config: config,
                            onTrackStarted: onTrackStarted,
                            onTrackApplied: onTrackApplied
                        )
                    }
                }
            }
        }
    }

    private func applySingle(
        track: AudioTrack,
        config: AppConfiguration,
        onTrackStarted: @escaping @Sendable (UUID) async -> Void,
        onTrackApplied: @escaping @Sendable (UUID, Result<Data, Error>) async -> Void
    ) async {
        await pauseGate.waitIfPaused()
        if Task.isCancelled { return }
        await onTrackStarted(track.id)

        do {
            let coverData: Data
            if let existingData = track.matchedCoverData {
                coverData = existingData
            } else if let candidate = track.selectedCandidate {
                let processed = try await searchEngine.fetchProcessedCover(for: candidate, config: config)
                coverData = processed.jpegData
            } else {
                throw ID3Error.invalidImageData
            }

            try id3Handler.writeCoverArt(imageData: coverData, mimeType: "image/jpeg", to: track.fileURL)
            await onTrackApplied(track.id, .success(coverData))
        } catch {
            await onTrackApplied(track.id, .failure(error))
        }
    }

    public func fetchCandidateCover(_ candidate: CoverCandidate, config: AppConfiguration) async throws -> ProcessedCover {
        try await searchEngine.fetchProcessedCover(for: candidate, config: config)
    }

    public func clearImageCache() async {
        await searchEngine.clearCache()
    }
}
