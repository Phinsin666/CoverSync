import Foundation

/// Recursively scans directories and/or individual MP3 files, reads ID3 metadata, and builds normalized queries.
public struct FileScanner: Sendable {
    private let id3Handler = ID3TagHandler()

    public init() {}

    /// Recursively scans a single `folderURL` for `.mp3` files.
    public func scanDirectory(
        _ folderURL: URL,
        onProgress: (@Sendable (Int, URL) -> Void)? = nil
    ) async -> [AudioTrack] {
        await scanURLs([folderURL], onProgress: onProgress)
    }

    /// Scans any mix of `.mp3` files and folders (recursively) and returns deduplicated `AudioTrack`s.
    public func scanURLs(
        _ inputURLs: [URL],
        onProgress: (@Sendable (Int, URL) -> Void)? = nil
    ) async -> [AudioTrack] {
        let mp3URLs = collectMP3URLs(from: inputURLs)
        var tracks: [AudioTrack] = []
        tracks.reserveCapacity(mp3URLs.count)

        for (index, url) in mp3URLs.enumerated() {
            if Task.isCancelled { break }
            let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey])
            let fileSize = Int64(resourceValues?.fileSize ?? 0)
            let metadata = (try? id3Handler.readMetadata(from: url)) ?? ID3Metadata()
            let query = TrackQueryParser.parse(fileURL: url, metadata: metadata)

            let existingHash: UInt64?
            if let coverData = metadata.embeddedCoverData {
                existingHash = PerceptualHash.compute(from: coverData)
            } else {
                existingHash = nil
            }

            let track = AudioTrack(
                fileURL: url,
                fileSize: fileSize,
                metadata: metadata,
                query: query,
                existingCoverPHash: existingHash
            )
            tracks.append(track)
            onProgress?(index + 1, url)
        }

        return tracks
    }

    private func collectMP3URLs(from inputURLs: [URL]) -> [URL] {
        let fm = FileManager.default
        var seenPaths: Set<String> = []
        var urls: [URL] = []

        func appendIfMP3(_ fileURL: URL) {
            let standardized = fileURL.standardizedFileURL
            guard standardized.pathExtension.lowercased() == "mp3",
                  !seenPaths.contains(standardized.path) else {
                return
            }
            seenPaths.insert(standardized.path)
            urls.append(standardized)
        }

        for url in inputURLs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    for case let fileURL as URL in enumerator {
                        appendIfMP3(fileURL)
                    }
                }
            } else {
                appendIfMP3(url)
            }
        }

        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
