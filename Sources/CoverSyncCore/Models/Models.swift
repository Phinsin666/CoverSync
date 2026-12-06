import Foundation

/// Supported cover art data sources.
public enum CoverSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case spotify = "Spotify"
    case netease = "网易云音乐"
    case qqMusic = "QQ音乐"
    case kugou = "酷狗音乐"
    case itunes = "Apple Music"
    case musicBrainz = "MusicBrainz"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .spotify: return "waveform.circle.fill"
        case .netease: return "music.note.house.fill"
        case .qqMusic: return "music.quarternote.3"
        case .kugou: return "hifispeaker.fill"
        case .itunes: return "applelogo"
        case .musicBrainz: return "opticaldisc.fill"
        }
    }

    public var badgeHex: String {
        switch self {
        case .spotify: return "#1DB954"
        case .netease: return "#E60026"
        case .qqMusic: return "#31C27C"
        case .kugou: return "#00A9FF"
        case .itunes: return "#FA243C"
        case .musicBrainz: return "#BA478F"
        }
    }

    public var requiresCredentials: Bool {
        self == .spotify
    }
}

/// Detected track version tags used to prevent matching studio tracks to remixes or live versions.
public enum TrackVersion: String, CaseIterable, Hashable, Codable, Sendable {
    case remix
    case live
    case acoustic
    case instrumental
    case dj
    case radioEdit
    case remastered
    case demo
    case cover
    case vip

    public var displayName: String {
        switch self {
        case .remix: return "Remix"
        case .live: return "Live"
        case .acoustic: return "Acoustic"
        case .instrumental: return "Instrumental"
        case .dj: return "DJ"
        case .radioEdit: return "Radio Edit"
        case .remastered: return "Remastered"
        case .demo: return "Demo"
        case .cover: return "Cover"
        case .vip: return "VIP"
        }
    }
}

/// Parsed ID3 metadata from a local MP3 file.
public struct ID3Metadata: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var embeddedCoverData: Data?
    public var embeddedCoverMimeType: String?
    public var hasID3v2Tag: Bool
    public var id3MajorVersion: UInt8?

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        embeddedCoverData: Data? = nil,
        embeddedCoverMimeType: String? = nil,
        hasID3v2Tag: Bool = false,
        id3MajorVersion: UInt8? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.embeddedCoverData = embeddedCoverData
        self.embeddedCoverMimeType = embeddedCoverMimeType
        self.hasID3v2Tag = hasID3v2Tag
        self.id3MajorVersion = id3MajorVersion
    }
}

/// Normalized query extracted from filename + ID3 tags.
public struct TrackQuery: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let versions: Set<TrackVersion>

    public init(title: String, artist: String, album: String, versions: Set<TrackVersion> = []) {
        self.title = title
        self.artist = artist
        self.album = album
        self.versions = versions
    }

    public var searchKeyword: String {
        let parts = [artist, title].filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " ")
        }
        return album
    }
}

/// A candidate cover returned by a CoverProvider.
public struct CoverCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let source: CoverSource
    public let title: String
    public let artist: String
    public let album: String
    public let imageURL: URL
    public let width: Int?
    public let height: Int?
    public var textScore: Double
    public var pHashSimilarity: Double?
    public var visualQualityScore: Double?
    public var finalScore: Double

    public init(
        id: String = UUID().uuidString,
        source: CoverSource,
        title: String,
        artist: String,
        album: String,
        imageURL: URL,
        width: Int? = nil,
        height: Int? = nil,
        textScore: Double = 0,
        pHashSimilarity: Double? = nil,
        visualQualityScore: Double? = nil,
        finalScore: Double = 0
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.artist = artist
        self.album = album
        self.imageURL = imageURL
        self.width = width
        self.height = height
        self.textScore = textScore
        self.pHashSimilarity = pHashSimilarity
        self.visualQualityScore = visualQualityScore
        self.finalScore = finalScore
    }
}

/// Lifecycle state of a single MP3 track in the batch workflow.
public enum TrackStatus: Equatable, Sendable {
    case idle
    case searching
    case matched
    case needsReview
    case applying
    case applied
    case failed(String)

    public var label: String {
        switch self {
        case .idle: return "待匹配"
        case .searching: return "搜索中"
        case .matched: return "已匹配"
        case .needsReview: return "待确认"
        case .applying: return "写入中"
        case .applied: return "已应用"
        case .failed: return "失败"
        }
    }
}

/// Represents a local MP3 file tracked by CoverSync.
public struct AudioTrack: Identifiable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let fileName: String
    public let fileSize: Int64
    public var metadata: ID3Metadata
    public var query: TrackQuery
    public var status: TrackStatus
    public var candidates: [CoverCandidate]
    public var selectedCandidateID: String?
    public var existingCoverPHash: UInt64?
    public var matchedCoverData: Data?
    public var matchedCoverDimensions: String?

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        fileSize: Int64 = 0,
        metadata: ID3Metadata,
        query: TrackQuery,
        status: TrackStatus = .idle,
        candidates: [CoverCandidate] = [],
        selectedCandidateID: String? = nil,
        existingCoverPHash: UInt64? = nil,
        matchedCoverData: Data? = nil,
        matchedCoverDimensions: String? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.fileName = fileURL.lastPathComponent
        self.fileSize = fileSize
        self.metadata = metadata
        self.query = query
        self.status = status
        self.candidates = candidates
        self.selectedCandidateID = selectedCandidateID
        self.existingCoverPHash = existingCoverPHash
        self.matchedCoverData = matchedCoverData
        self.matchedCoverDimensions = matchedCoverDimensions
    }

    public var selectedCandidate: CoverCandidate? {
        if let selectedCandidateID {
            return candidates.first { $0.id == selectedCandidateID }
        }
        return candidates.first
    }

    public var displayTitle: String {
        if let t = metadata.title, !t.isEmpty { return t }
        return query.title.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : query.title
    }

    public var displayArtist: String {
        if let a = metadata.artist, !a.isEmpty { return a }
        return query.artist.isEmpty ? "未知艺术家" : query.artist
    }

    public var displayAlbum: String {
        if let al = metadata.album, !al.isEmpty { return al }
        return query.album.isEmpty ? "未知专辑" : query.album
    }
}

/// User-configurable preferences for matching, sources, and image processing.
public struct AppConfiguration: Codable, Equatable, Sendable {
    public var enabledSources: [CoverSource]
    public var spotifyClientID: String
    public var spotifyClientSecret: String
    public var minResolution: Int
    public var targetOutputSize: Int
    public var maxConcurrency: Int
    public var autoTrimBorders: Bool
    public var usePHashFallback: Bool
    public var overwriteExistingCover: Bool

    public init(
        enabledSources: [CoverSource] = [.spotify, .netease, .qqMusic, .kugou, .itunes, .musicBrainz],
        spotifyClientID: String = "",
        spotifyClientSecret: String = "",
        minResolution: Int = 500,
        targetOutputSize: Int = 1000,
        maxConcurrency: Int = 4,
        autoTrimBorders: Bool = true,
        usePHashFallback: Bool = true,
        overwriteExistingCover: Bool = true
    ) {
        self.enabledSources = enabledSources
        self.spotifyClientID = spotifyClientID
        self.spotifyClientSecret = spotifyClientSecret
        self.minResolution = minResolution
        self.targetOutputSize = targetOutputSize
        self.maxConcurrency = maxConcurrency
        self.autoTrimBorders = autoTrimBorders
        self.usePHashFallback = usePHashFallback
        self.overwriteExistingCover = overwriteExistingCover
    }
}
