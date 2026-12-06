import Foundation

// MARK: - 1. Spotify Web API Provider

public actor SpotifyTokenManager {
    private var accessToken: String?
    private var expiresAt: Date = .distantPast
    private var cachedClientID: String = ""
    private var cachedClientSecret: String = ""

    public init() {}

    public func token(clientID: String, clientSecret: String) async throws -> String {
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            throw ProviderError.missingCredentials(.spotify)
        }

        if let token = accessToken,
           Date() < expiresAt.addingTimeInterval(-30),
           cachedClientID == clientID,
           cachedClientSecret == clientSecret {
            return token
        }

        let authString = "\(clientID):\(clientSecret)"
        guard let authData = authString.data(using: .utf8) else {
            throw ProviderError.missingCredentials(.spotify)
        }

        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("Basic \(authData.base64EncodedString())", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "grant_type=client_credentials".data(using: .utf8)

        let data = try await NetworkClient.shared.fetchData(for: request)
        struct TokenResponse: Decodable {
            let access_token: String
            let expires_in: Int
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        self.accessToken = decoded.access_token
        self.expiresAt = Date().addingTimeInterval(TimeInterval(decoded.expires_in))
        self.cachedClientID = clientID
        self.cachedClientSecret = clientSecret
        return decoded.access_token
    }
}

public struct SpotifyProvider: CoverProvider {
    public let source: CoverSource = .spotify
    private let clientID: String
    private let clientSecret: String
    private let tokenManager: SpotifyTokenManager

    public init(clientID: String, clientSecret: String, tokenManager: SpotifyTokenManager) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.tokenManager = tokenManager
    }

    public func search(query: TrackQuery, limit: Int = 6) async throws -> [CoverCandidate] {
        let token = try await tokenManager.token(clientID: clientID, clientSecret: clientSecret)

        var qParts: [String] = []
        if !query.title.isEmpty { qParts.append("track:\(query.title)") }
        if !query.artist.isEmpty { qParts.append("artist:\(query.artist)") }
        let searchExpr = qParts.isEmpty ? query.searchKeyword : qParts.joined(separator: " ")

        var components = URLComponents(string: "https://api.spotify.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: searchExpr),
            URLQueryItem(name: "type", value: "track"),
            URLQueryItem(name: "limit", value: String(limit))
        ]

        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data = try await NetworkClient.shared.fetchData(for: request)
        return try decodeSpotifyTracks(data)
    }

    private func decodeSpotifyTracks(_ data: Data) throws -> [CoverCandidate] {
        struct Response: Decodable {
            struct Tracks: Decodable { let items: [TrackItem] }
            struct TrackItem: Decodable {
                let id: String
                let name: String
                let artists: [Artist]
                let album: Album
            }
            struct Artist: Decodable { let name: String }
            struct Album: Decodable {
                let name: String
                let images: [ImageItem]
            }
            struct ImageItem: Decodable {
                let url: String
                let width: Int?
                let height: Int?
            }
            let tracks: Tracks
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.tracks.items.compactMap { item in
            // Pick highest resolution square image
            guard let bestImg = item.album.images.max(by: { ($0.width ?? 0) < ($1.width ?? 0) }),
                  let imgURL = URL(string: bestImg.url) else {
                return nil
            }
            let artistName = item.artists.map(\.name).joined(separator: ", ")
            return CoverCandidate(
                id: "spotify-\(item.id)",
                source: .spotify,
                title: item.name,
                artist: artistName,
                album: item.album.name,
                imageURL: imgURL,
                width: bestImg.width,
                height: bestImg.height
            )
        }
    }
}

// MARK: - 2. 网易云音乐 (NetEase Cloud Music) Provider

public struct NetEaseProvider: CoverProvider {
    public let source: CoverSource = .netease

    public init() {}

    public func search(query: TrackQuery, limit: Int = 6) async throws -> [CoverCandidate] {
        var components = URLComponents(string: "https://music.163.com/api/cloudsearch/pc")!
        components.queryItems = [
            URLQueryItem(name: "s", value: query.searchKeyword),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let data = try await NetworkClient.shared.fetchData(for: request)

        struct Response: Decodable {
            struct Result: Decodable { let songs: [Song]? }
            struct Song: Decodable {
                let id: Int
                let name: String
                let ar: [Artist]?
                let al: Album?
            }
            struct Artist: Decodable { let name: String }
            struct Album: Decodable {
                let name: String?
                let picUrl: String?
            }
            let result: Result?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return (decoded.result?.songs ?? []).compactMap { song in
            guard var picStr = song.al?.picUrl, !picStr.isEmpty else { return nil }
            if picStr.hasPrefix("http://") {
                picStr = picStr.replacingOccurrences(of: "http://", with: "https://")
            }
            // Request 1000x1000 HD artwork
            let hdStr = picStr.contains("?") ? picStr : "\(picStr)?param=1000y1000"
            guard let imgURL = URL(string: hdStr) else { return nil }
            let artistName = (song.ar ?? []).map(\.name).joined(separator: ", ")
            return CoverCandidate(
                id: "netease-\(song.id)",
                source: .netease,
                title: song.name,
                artist: artistName,
                album: song.al?.name ?? "",
                imageURL: imgURL,
                width: 1000,
                height: 1000
            )
        }
    }
}

// MARK: - 3. QQ 音乐 Provider

public struct QQMusicProvider: CoverProvider {
    public let source: CoverSource = .qqMusic

    public init() {}

    public func search(query: TrackQuery, limit: Int = 6) async throws -> [CoverCandidate] {
        var components = URLComponents(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")!
        components.queryItems = [
            URLQueryItem(name: "w", value: query.searchKeyword),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "n", value: String(limit)),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "cr", value: "1")
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue("https://y.qq.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let data = try await NetworkClient.shared.fetchData(for: request)

        struct Response: Decodable {
            struct DataBody: Decodable { let song: SongList? }
            struct SongList: Decodable { let list: [SongItem]? }
            struct SongItem: Decodable {
                let songmid: String?
                let songname: String?
                let albumname: String?
                let albummid: String?
                let singer: [Singer]?
            }
            struct Singer: Decodable { let name: String }
            let data: DataBody?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return (decoded.data?.song?.list ?? []).compactMap { item in
            guard let albumMid = item.albummid, !albumMid.isEmpty,
                  let imgURL = URL(string: "https://y.gtimg.cn/music/photo_new/T002R800x800M000\(albumMid).jpg") else {
                return nil
            }
            let artistName = (item.singer ?? []).map(\.name).joined(separator: ", ")
            return CoverCandidate(
                id: "qq-\(item.songmid ?? UUID().uuidString)",
                source: .qqMusic,
                title: item.songname ?? "",
                artist: artistName,
                album: item.albumname ?? "",
                imageURL: imgURL,
                width: 800,
                height: 800
            )
        }
    }
}

// MARK: - 4. 酷狗音乐 (Kugou Music) Provider

public struct KugouProvider: CoverProvider {
    public let source: CoverSource = .kugou

    public init() {}

    public func search(query: TrackQuery, limit: Int = 6) async throws -> [CoverCandidate] {
        var components = URLComponents(string: "https://mobilecdn.kugou.com/api/v3/search/song")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "keyword", value: query.searchKeyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: String(limit))
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let data = try await NetworkClient.shared.fetchData(for: request)

        struct SearchResp: Decodable {
            struct DataBody: Decodable { let info: [SongInfo]? }
            struct SongInfo: Decodable {
                let hash: String?
                let songname: String?
                let singername: String?
                let album_name: String?
                let album_id: String?
            }
            let data: DataBody?
        }

        let decoded = try JSONDecoder().decode(SearchResp.self, from: data)
        let items = decoded.data?.info ?? []

        // Resolve album cover URL for top hits
        var candidates: [CoverCandidate] = []
        for item in items.prefix(min(limit, 4)) {
            guard let hash = item.hash, !hash.isEmpty else { continue }
            if let coverURL = try? await resolveKugouCover(hash: hash) {
                candidates.append(CoverCandidate(
                    id: "kugou-\(hash)",
                    source: .kugou,
                    title: item.songname ?? "",
                    artist: item.singername ?? "",
                    album: item.album_name ?? "",
                    imageURL: coverURL,
                    width: 800,
                    height: 800
                ))
            }
        }
        return candidates
    }

    private func resolveKugouCover(hash: String) async throws -> URL? {
        var components = URLComponents(string: "https://m.kugou.com/app/i/getSongInfo.php")!
        components.queryItems = [
            URLQueryItem(name: "cmd", value: "playInfo"),
            URLQueryItem(name: "hash", value: hash)
        ]
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let data = try await NetworkClient.shared.fetchData(for: req, maxRetries: 1)
        struct InfoResp: Decodable {
            let album_img: String?
            let imgUrl: String?
        }
        let info = try JSONDecoder().decode(InfoResp.self, from: data)
        guard var template = info.album_img ?? info.imgUrl, !template.isEmpty else { return nil }
        template = template.replacingOccurrences(of: "{size}", with: "800")
        if template.hasPrefix("http://") {
            template = template.replacingOccurrences(of: "http://", with: "https://")
        }
        return URL(string: template)
    }
}

// MARK: - 5. Apple Music / iTunes Search API Provider (Zero-Auth HD Fallback)

public struct ITunesProvider: CoverProvider {
    public let source: CoverSource = .itunes

    public init() {}

    public func search(query: TrackQuery, limit: Int = 6) async throws -> [CoverCandidate] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: query.searchKeyword),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components.url else { return [] }

        let request = URLRequest(url: url)
        let data = try await NetworkClient.shared.fetchData(for: request)

        struct Response: Decodable {
            struct Item: Decodable {
                let trackId: Int?
                let trackName: String?
                let artistName: String?
                let collectionName: String?
                let artworkUrl100: String?
            }
            let results: [Item]
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.results.compactMap { item in
            guard let art100 = item.artworkUrl100 else { return nil }
            let artHD = art100.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
            guard let imgURL = URL(string: artHD) else { return nil }
            return CoverCandidate(
                id: "itunes-\(item.trackId ?? Int.random(in: 1...999999))",
                source: .itunes,
                title: item.trackName ?? "",
                artist: item.artistName ?? "",
                album: item.collectionName ?? "",
                imageURL: imgURL,
                width: 1000,
                height: 1000
            )
        }
    }
}

// MARK: - 6. MusicBrainz + Cover Art Archive Provider

public struct MusicBrainzProvider: CoverProvider {
    public let source: CoverSource = .musicBrainz

    public init() {}

    public func search(query: TrackQuery, limit: Int = 5) async throws -> [CoverCandidate] {
        var luceneParts: [String] = []
        if !query.title.isEmpty { luceneParts.append("recording:\"\(query.title)\"") }
        if !query.artist.isEmpty { luceneParts.append("artist:\"\(query.artist)\"") }
        let expr = luceneParts.isEmpty ? query.searchKeyword : luceneParts.joined(separator: " AND ")

        var components = URLComponents(string: "https://musicbrainz.org/ws/2/recording/")!
        components.queryItems = [
            URLQueryItem(name: "query", value: expr),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue("CoverSync/1.0 (https://github.com/coversync-macos)", forHTTPHeaderField: "User-Agent")

        let data = try await NetworkClient.shared.fetchData(for: request)

        struct Response: Decodable {
            struct Recording: Decodable {
                let id: String
                let title: String
                let artistCredit: [ArtistCredit]?
                let releases: [Release]?

                enum CodingKeys: String, CodingKey {
                    case id, title, releases
                    case artistCredit = "artist-credit"
                }
            }
            struct ArtistCredit: Decodable { let name: String? }
            struct Release: Decodable {
                let id: String
                let title: String?
            }
            let recordings: [Recording]?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        var candidates: [CoverCandidate] = []
        var seenReleases: Set<String> = []

        for rec in decoded.recordings ?? [] {
            guard let release = rec.releases?.first, !seenReleases.contains(release.id) else { continue }
            seenReleases.insert(release.id)
            guard let imgURL = URL(string: "https://coverartarchive.org/release/\(release.id)/front-1200") else { continue }
            let artistName = (rec.artistCredit ?? []).compactMap(\.name).joined(separator: ", ")
            candidates.append(CoverCandidate(
                id: "mb-\(release.id)",
                source: .musicBrainz,
                title: rec.title,
                artist: artistName,
                album: release.title ?? "",
                imageURL: imgURL,
                width: 1200,
                height: 1200
            ))
        }
        return candidates
    }
}
