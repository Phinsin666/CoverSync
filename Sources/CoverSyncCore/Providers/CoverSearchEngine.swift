import Foundation

public struct MatchResult: Sendable {
    public let candidates: [CoverCandidate]
    public let bestProcessedCover: ProcessedCover?
    public let isHighConfidence: Bool
}

/// Orchestrates multi-source cover art search, hybrid text + pHash ranking, and Spotify-style visual validation.
public actor CoverSearchEngine {
    private let tokenManager = SpotifyTokenManager()
    private let matcher = TrackMatcher()
    private let imageProcessor = CoverImageProcessor()

    /// Bounded in-memory image cache (max ~40MB) to prevent memory leaks during large batch runs.
    private var imageCache: [URL: Data] = [:]
    private var cacheOrder: [URL] = []
    private var cacheBytes: Int = 0
    private let maxCacheBytes = 40 * 1024 * 1024

    public init() {}

    public func clearCache() {
        imageCache.removeAll()
        cacheOrder.removeAll()
        cacheBytes = 0
    }

    /// Searches enabled providers, ranks candidates, and optionally runs pHash visual fallback.
    public func findBestCover(
        for track: AudioTrack,
        config: AppConfiguration
    ) async -> MatchResult {
        let providers = buildProviders(config: config)
        guard !providers.isEmpty else {
            return MatchResult(candidates: [], bestProcessedCover: nil, isHighConfidence: false)
        }

        // Fan out across enabled providers concurrently
        var rawCandidates: [CoverCandidate] = []
        await withTaskGroup(of: [CoverCandidate].self) { group in
            for provider in providers {
                group.addTask {
                    (try? await provider.search(query: track.query, limit: 5)) ?? []
                }
            }
            for await batch in group {
                rawCandidates.append(contentsOf: batch)
            }
        }

        guard !rawCandidates.isEmpty else {
            return MatchResult(candidates: [], bestProcessedCover: nil, isHighConfidence: false)
        }

        // Phase 1: Score all candidates by text + version consistency
        let sourcePriority = Dictionary(uniqueKeysWithValues: config.enabledSources.enumerated().map { ($1, $0) })
        var scored = rawCandidates.map { candidate -> CoverCandidate in
            var c = candidate
            c.textScore = matcher.scoreTextMatch(query: track.query, candidate: candidate)
            let priorityBonus = max(0.0, 0.03 - Double(sourcePriority[candidate.source] ?? 5) * 0.005)
            c.finalScore = min(1.0, c.textScore + priorityBonus)
            return c
        }
        scored.sort { $0.finalScore > $1.finalScore }

        // Keep top 8 unique cover URLs for visual inspection / pHash fallback
        var uniqueTop: [CoverCandidate] = []
        var seenURLs: Set<URL> = []
        for c in scored where !seenURLs.contains(c.imageURL) {
            seenURLs.insert(c.imageURL)
            uniqueTop.append(c)
            if uniqueTop.count >= 8 { break }
        }

        let topTextScore = uniqueTop.first?.textScore ?? 0
        let shouldRunPHash = config.usePHashFallback
            && track.existingCoverPHash != nil
            && topTextScore < 0.88

        // Phase 2: Download & validate candidate images (evaluate top 4 when pHash fallback is active, else top 2)
        let evalCount = shouldRunPHash ? min(4, uniqueTop.count) : min(2, uniqueTop.count)
        var bestProcessedByID: [String: ProcessedCover] = [:]

        for idx in 0..<evalCount {
            if Task.isCancelled { break }
            let candidate = uniqueTop[idx]
            guard let rawImg = try? await downloadImage(from: candidate.imageURL) else { continue }

            if let processed = try? imageProcessor.process(
                rawData: rawImg,
                minResolution: config.minResolution,
                targetSize: config.targetOutputSize,
                trimBorders: config.autoTrimBorders
            ) {
                bestProcessedByID[candidate.id] = processed
                uniqueTop[idx].visualQualityScore = processed.visualQualityScore

                if let localHash = track.existingCoverPHash, let remoteHash = processed.pHash {
                    let sim = PerceptualHash.similarity(localHash, remoteHash)
                    uniqueTop[idx].pHashSimilarity = sim
                }

                uniqueTop[idx].finalScore = matcher.computeFinalScore(
                    textScore: uniqueTop[idx].textScore,
                    pHashSimilarity: uniqueTop[idx].pHashSimilarity,
                    visualQualityScore: uniqueTop[idx].visualQualityScore
                )
            } else {
                // Penalize candidates that fail visual quality/aspect ratio/resolution checks
                uniqueTop[idx].visualQualityScore = 0.2
                uniqueTop[idx].finalScore *= 0.65
            }
        }

        uniqueTop.sort { $0.finalScore > $1.finalScore }

        // Ensure the top candidate has processed cover data ready
        var bestProcessed: ProcessedCover? = nil
        if let top = uniqueTop.first {
            if let existing = bestProcessedByID[top.id] {
                bestProcessed = existing
            } else if let rawImg = try? await downloadImage(from: top.imageURL) {
                bestProcessed = try? imageProcessor.process(
                    rawData: rawImg,
                    minResolution: min(300, config.minResolution),
                    targetSize: config.targetOutputSize,
                    trimBorders: config.autoTrimBorders
                )
            }
        }

        let isHighConfidence = (uniqueTop.first?.finalScore ?? 0) >= 0.72 && bestProcessed != nil
        return MatchResult(
            candidates: uniqueTop,
            bestProcessedCover: bestProcessed,
            isHighConfidence: isHighConfidence
        )
    }

    /// Downloads and processes a specific candidate (e.g. when the user manually picks an alternative).
    public func fetchProcessedCover(
        for candidate: CoverCandidate,
        config: AppConfiguration
    ) async throws -> ProcessedCover {
        let rawData = try await downloadImage(from: candidate.imageURL)
        return try imageProcessor.process(
            rawData: rawData,
            minResolution: min(300, config.minResolution),
            targetSize: config.targetOutputSize,
            trimBorders: config.autoTrimBorders
        )
    }

    // MARK: - Helpers

    private func buildProviders(config: AppConfiguration) -> [any CoverProvider] {
        var list: [any CoverProvider] = []
        for source in config.enabledSources {
            switch source {
            case .spotify:
                if !config.spotifyClientID.isEmpty && !config.spotifyClientSecret.isEmpty {
                    list.append(SpotifyProvider(
                        clientID: config.spotifyClientID,
                        clientSecret: config.spotifyClientSecret,
                        tokenManager: tokenManager
                    ))
                }
            case .netease:
                list.append(NetEaseProvider())
            case .qqMusic:
                list.append(QQMusicProvider())
            case .kugou:
                list.append(KugouProvider())
            case .itunes:
                list.append(ITunesProvider())
            case .musicBrainz:
                list.append(MusicBrainzProvider())
            }
        }
        return list
    }

    private func downloadImage(from url: URL) async throws -> Data {
        if let cached = imageCache[url] {
            return cached
        }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        let data = try await NetworkClient.shared.fetchData(for: request, maxRetries: 1)

        // Store in bounded LRU-like cache
        if data.count < maxCacheBytes / 4 {
            imageCache[url] = data
            cacheOrder.append(url)
            cacheBytes += data.count
            while cacheBytes > maxCacheBytes, !cacheOrder.isEmpty {
                let oldest = cacheOrder.removeFirst()
                if let removed = imageCache.removeValue(forKey: oldest) {
                    cacheBytes -= removed.count
                }
            }
        }
        return data
    }
}
