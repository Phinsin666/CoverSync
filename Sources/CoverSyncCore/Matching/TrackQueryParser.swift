import Foundation

/// Cleans irregular MP3 filenames, merges with ID3 metadata, and extracts version tags (Remix, Live, etc.).
public enum TrackQueryParser {
    private static let versionPatterns: [(TrackVersion, [String])] = [
        (.remix, ["remix", "rmx", "bootleg", "mashup", "混音", "重混"]),
        (.live, ["live", "concert", "unplugged", "现场", "演唱会"]),
        (.acoustic, ["acoustic", "原声", "木吉他"]),
        (.instrumental, ["instrumental", "karaoke", "off vocal", "伴奏", "纯音乐"]),
        (.dj, ["dj版", "dj ", " dj", "club mix", "extended mix"]),
        (.radioEdit, ["radio edit", "single version"]),
        (.remastered, ["remaster", "remastered", "重制"]),
        (.demo, ["demo", "小样"]),
        (.cover, ["cover", "翻唱"]),
        (.vip, ["vip mix", "vip edit"])
    ]

    /// Parses a local MP3 URL + ID3 metadata into a clean `TrackQuery`.
    public static func parse(fileURL: URL, metadata: ID3Metadata) -> TrackQuery {
        let rawBaseName = fileURL.deletingPathExtension().lastPathComponent
        let (fileArtist, fileTitle, fileAlbum) = parseFileName(rawBaseName)

        let title = pickPreferred(metadata.title, fallback: fileTitle)
        let artist = pickPreferred(metadata.artist, fallback: fileArtist)
        let album = pickPreferred(metadata.album, fallback: fileAlbum)

        let combinedForVersion = [rawBaseName, metadata.title ?? "", metadata.album ?? ""].joined(separator: " ")
        let versions = detectVersions(in: combinedForVersion)

        return TrackQuery(
            title: cleanText(title),
            artist: cleanText(artist),
            album: cleanText(album),
            versions: versions
        )
    }

    /// Detects version tags (Remix, Live, Acoustic, etc.) from any track title or filename.
    public static func detectVersions(in text: String) -> Set<TrackVersion> {
        let lower = text.lowercased()
        var result: Set<TrackVersion> = []
        for (version, keywords) in versionPatterns {
            for kw in keywords {
                if lower.contains(kw) {
                    result.insert(version)
                    break
                }
            }
        }
        return result
    }

    /// Normalizes a string for fuzzy comparison (lowercased, strips punctuation/noise tags).
    public static func normalizeForComparison(_ text: String) -> String {
        var s = stripQualityNoise(text).lowercased()
        // Normalize full-width characters and underscores
        s = s.replacingOccurrences(of: "_", with: " ")
        s = s.replacingOccurrences(of: "　", with: " ")

        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let filteredScalars = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " }
        let collapsed = String(filteredScalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return collapsed
    }

    // MARK: - Internal Parsing

    private static func parseFileName(_ baseName: String) -> (artist: String, title: String, album: String) {
        var cleaned = stripQualityNoise(baseName)
        cleaned = cleaned.replacingOccurrences(of: "_", with: " ")

        // Strip leading track numbers like "01. ", "01 - ", "12 ", "CD1-03 "
        cleaned = cleaned.replacingOccurrences(
            of: #"^(?:cd\d+[\s\-_]*)?\d{1,3}[\.\-\s_]+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Split on common delimiters (" - ", " – ", " — ")
        let separators = [" - ", " – ", " — "]
        for sep in separators {
            let parts = cleaned.components(separatedBy: sep)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count == 2 {
                return (artist: parts[0], title: parts[1], album: "")
            } else if parts.count >= 3 {
                return (artist: parts[0], title: parts.last ?? "", album: parts[1])
            }
        }

        // Single hyphen without spaces if clearly separating artist-title
        if cleaned.contains("-"), !cleaned.contains(" ") {
            let parts = cleaned.split(separator: "-", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                return (artist: parts[0], title: parts[1], album: "")
            }
        }

        return (artist: "", title: cleaned, album: "")
    }

    private static func stripQualityNoise(_ input: String) -> String {
        var s = input
        // Remove bracketed audio quality/source tags like [FLAC], (320kbps), 【无损】, [HQ], (Official Audio)
        let noiseRegexes = [
            #"[\[\(【（](?:flac|mp3|wav|alac|aac|hq|sq|lossless|320k(?:bps)?|128k(?:bps)?|无损|高品质|官方|official\s*(?:audio|video|mv)?|lyrics?|hd|4k)[\]\)】）]"#,
            #"\b(?:320kbps|128kbps|flac|lossless)\b"#
        ]
        for pattern in noiseRegexes {
            s = s.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        return s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanText(_ text: String) -> String {
        stripQualityNoise(text)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_")))
    }

    private static func pickPreferred(_ primary: String?, fallback: String) -> String {
        if let p = primary?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return p
        }
        return fallback
    }
}
