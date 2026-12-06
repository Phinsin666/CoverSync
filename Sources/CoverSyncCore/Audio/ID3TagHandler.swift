import Foundation

public enum ID3Error: LocalizedError, Sendable {
    case fileNotReadable(URL)
    case invalidImageData
    case writeFailed(URL, String)

    public var errorDescription: String? {
        switch self {
        case .fileNotReadable(let url):
            return "无法读取 MP3 文件: \(url.lastPathComponent)"
        case .invalidImageData:
            return "无效的封面图片数据"
        case .writeFailed(let url, let reason):
            return "写入 ID3 标签失败 (\(url.lastPathComponent)): \(reason)"
        }
    }
}

/// Pure-Swift ID3v2.2 / v2.3 / v2.4 (and ID3v1 fallback) reader & ID3v2.3 APIC writer.
public struct ID3TagHandler: Sendable {
    public init() {}

    // MARK: - Reading

    public func readMetadata(from url: URL) throws -> ID3Metadata {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ID3Error.fileNotReadable(url)
        }
        defer { try? handle.close() }

        var metadata = ID3Metadata()

        // Read first 10 bytes for ID3v2 header
        guard let header = try? handle.read(upToCount: 10), header.count == 10 else {
            return metadata
        }

        if header[0] == 0x49, header[1] == 0x44, header[2] == 0x33 { // "ID3"
            let majorVersion = header[3]
            let flags = header[5]
            let tagSize = decodeSyncSafeInt(header[6], header[7], header[8], header[9])

            metadata.hasID3v2Tag = true
            metadata.id3MajorVersion = majorVersion

            if tagSize > 0, let rawBody = try? handle.read(upToCount: tagSize) {
                let body = (flags & 0x80) != 0 ? removeUnsynchronisation(rawBody) : rawBody
                parseID3v2Frames(body: body, majorVersion: majorVersion, hasExtendedHeader: (flags & 0x40) != 0, into: &metadata)
            }
        }

        // Fallback to ID3v1 at EOF if title/artist/album are missing
        if metadata.title == nil || metadata.artist == nil || metadata.album == nil {
            if let fileSize = try? handle.seekToEnd(), fileSize >= 128 {
                try? handle.seek(toOffset: fileSize - 128)
                if let tail = try? handle.read(upToCount: 128), tail.count == 128,
                   tail[0] == 0x54, tail[1] == 0x41, tail[2] == 0x47 { // "TAG"
                    let v1Title = decodeID3v1String(tail.subdata(in: 3..<33))
                    let v1Artist = decodeID3v1String(tail.subdata(in: 33..<63))
                    let v1Album = decodeID3v1String(tail.subdata(in: 63..<93))
                    if metadata.title == nil, !v1Title.isEmpty { metadata.title = v1Title }
                    if metadata.artist == nil, !v1Artist.isEmpty { metadata.artist = v1Artist }
                    if metadata.album == nil, !v1Album.isEmpty { metadata.album = v1Album }
                }
            }
        }

        return metadata
    }

    // MARK: - Writing Cover Art (ID3v2.3 APIC)

    /// Embeds cover art (JPEG or PNG) into the MP3's ID3v2 tag using atomic replacement.
    /// Preserves all existing non-APIC frames (title, artist, album, lyrics, etc.).
    public func writeCoverArt(
        imageData: Data,
        mimeType: String = "image/jpeg",
        to url: URL
    ) throws {
        guard !imageData.isEmpty else {
            throw ID3Error.invalidImageData
        }

        let originalData: Data
        do {
            originalData = try Data(contentsOf: url)
        } catch {
            throw ID3Error.fileNotReadable(url)
        }

        let newAPICFrame = buildAPICFrame(imageData: imageData, mimeType: mimeType, id3Version: 3)
        let updatedFileData: Data

        if originalData.count >= 10,
           originalData[0] == 0x49, originalData[1] == 0x44, originalData[2] == 0x33 {
            let majorVersion = originalData[3]
            let flags = originalData[5]
            let tagSize = decodeSyncSafeInt(originalData[6], originalData[7], originalData[8], originalData[9])
            let audioStartOffset = min(10 + tagSize, originalData.count)
            let audioPayload = originalData.subdata(in: audioStartOffset..<originalData.count)

            if majorVersion == 3 || majorVersion == 4 {
                let rawTagBody = originalData.subdata(in: 10..<audioStartOffset)
                let tagBody = (flags & 0x80) != 0 ? removeUnsynchronisation(rawTagBody) : rawTagBody

                var preservedFrames = extractNonAPICFrames(
                    body: tagBody,
                    majorVersion: majorVersion,
                    hasExtendedHeader: (flags & 0x40) != 0
                )
                // Re-encode APIC using the same major version (3 or 4)
                let apic = buildAPICFrame(imageData: imageData, mimeType: mimeType, id3Version: majorVersion)
                preservedFrames.append(apic)

                // Add small padding (256 bytes) for standard ID3v2 compliance
                let padding = Data(repeating: 0, count: 256)
                var newTagBody = Data()
                for frame in preservedFrames {
                    newTagBody.append(frame)
                }
                newTagBody.append(padding)

                let header = buildID3v2Header(majorVersion: majorVersion, bodySize: newTagBody.count)
                var combined = Data(capacity: header.count + newTagBody.count + audioPayload.count)
                combined.append(header)
                combined.append(newTagBody)
                combined.append(audioPayload)
                updatedFileData = combined
            } else {
                // Upgrade ID3v2.2 -> ID3v2.3 while preserving basic text frames
                let existingMeta = (try? readMetadata(from: url)) ?? ID3Metadata()
                let upgradedBody = buildFreshTagBody(
                    title: existingMeta.title,
                    artist: existingMeta.artist,
                    album: existingMeta.album,
                    apicFrame: newAPICFrame
                )
                let header = buildID3v2Header(majorVersion: 3, bodySize: upgradedBody.count)
                var combined = Data(capacity: header.count + upgradedBody.count + audioPayload.count)
                combined.append(header)
                combined.append(upgradedBody)
                combined.append(audioPayload)
                updatedFileData = combined
            }
        } else {
            // No existing ID3v2 tag -> create fresh ID3v2.3 tag, preserving ID3v1 text if present
            let existingMeta = (try? readMetadata(from: url)) ?? ID3Metadata()
            let freshBody = buildFreshTagBody(
                title: existingMeta.title,
                artist: existingMeta.artist,
                album: existingMeta.album,
                apicFrame: newAPICFrame
            )
            let header = buildID3v2Header(majorVersion: 3, bodySize: freshBody.count)
            var combined = Data(capacity: header.count + freshBody.count + originalData.count)
            combined.append(header)
            combined.append(freshBody)
            combined.append(originalData)
            updatedFileData = combined
        }

        do {
            try updatedFileData.write(to: url, options: .atomic)
        } catch {
            throw ID3Error.writeFailed(url, error.localizedDescription)
        }
    }

    // MARK: - Internal Frame Parsing

    private func parseID3v2Frames(
        body: Data,
        majorVersion: UInt8,
        hasExtendedHeader: Bool,
        into metadata: inout ID3Metadata
    ) {
        var offset = 0

        if hasExtendedHeader && body.count >= 4 {
            let extSize = majorVersion == 4
                ? decodeSyncSafeInt(body[0], body[1], body[2], body[3])
                : decodeBigEndianUInt32(body, at: 0)
            offset += (majorVersion == 4 ? extSize : extSize + 4)
        }

        if majorVersion == 2 {
            // ID3v2.2: 3-byte frame ID + 3-byte size
            while offset + 6 <= body.count {
                if body[offset] == 0 { break }
                let idData = body.subdata(in: offset..<(offset + 3))
                guard let frameID = String(data: idData, encoding: .ascii) else { break }
                let size = (Int(body[offset + 3]) << 16) | (Int(body[offset + 4]) << 8) | Int(body[offset + 5])
                offset += 6
                guard size > 0, offset + size <= body.count else { break }
                let frameData = body.subdata(in: offset..<(offset + size))
                offset += size

                switch frameID {
                case "TT2": metadata.title = decodeTextFrame(frameData)
                case "TP1": metadata.artist = decodeTextFrame(frameData)
                case "TAL": metadata.album = decodeTextFrame(frameData)
                case "PIC":
                    if let pic = parsePICv22Frame(frameData) {
                        metadata.embeddedCoverMimeType = pic.mime
                        metadata.embeddedCoverData = pic.data
                    }
                default:
                    break
                }
            }
            return
        }

        // ID3v2.3 & ID3v2.4: 4-byte frame ID + 4-byte size + 2-byte flags
        while offset + 10 <= body.count {
            if body[offset] == 0 { break }
            let idData = body.subdata(in: offset..<(offset + 4))
            guard let frameID = String(data: idData, encoding: .ascii),
                  frameID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                break
            }

            let frameSize: Int
            if majorVersion == 4 {
                frameSize = decodeSyncSafeInt(body[offset + 4], body[offset + 5], body[offset + 6], body[offset + 7])
            } else {
                frameSize = decodeBigEndianUInt32(body, at: offset + 4)
            }

            let frameFlags1 = body[offset + 9]
            offset += 10
            guard frameSize > 0, offset + frameSize <= body.count else { break }

            var frameData = body.subdata(in: offset..<(offset + frameSize))
            offset += frameSize

            // Handle per-frame unsynchronisation in ID3v2.4
            if majorVersion == 4 && (frameFlags1 & 0x02) != 0 {
                frameData = removeUnsynchronisation(frameData)
            }

            switch frameID {
            case "TIT2":
                metadata.title = decodeTextFrame(frameData)
            case "TPE1":
                metadata.artist = decodeTextFrame(frameData)
            case "TALB":
                metadata.album = decodeTextFrame(frameData)
            case "APIC":
                if metadata.embeddedCoverData == nil, let pic = parseAPICFrame(frameData) {
                    metadata.embeddedCoverMimeType = pic.mime
                    metadata.embeddedCoverData = pic.data
                }
            default:
                break
            }
        }
    }

    private func extractNonAPICFrames(body: Data, majorVersion: UInt8, hasExtendedHeader: Bool) -> [Data] {
        var result: [Data] = []
        var offset = 0

        if hasExtendedHeader && body.count >= 4 {
            let extSize = majorVersion == 4
                ? decodeSyncSafeInt(body[0], body[1], body[2], body[3])
                : decodeBigEndianUInt32(body, at: 0)
            offset += (majorVersion == 4 ? extSize : extSize + 4)
        }

        while offset + 10 <= body.count {
            if body[offset] == 0 { break }
            let idData = body.subdata(in: offset..<(offset + 4))
            guard let frameID = String(data: idData, encoding: .ascii),
                  frameID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                break
            }

            let frameSize = majorVersion == 4
                ? decodeSyncSafeInt(body[offset + 4], body[offset + 5], body[offset + 6], body[offset + 7])
                : decodeBigEndianUInt32(body, at: offset + 4)

            guard frameSize > 0, offset + 10 + frameSize <= body.count else { break }
            let rawFrame = body.subdata(in: offset..<(offset + 10 + frameSize))
            offset += 10 + frameSize

            if frameID != "APIC" {
                result.append(rawFrame)
            }
        }
        return result
    }

    // MARK: - Frame Builders

    private func buildID3v2Header(majorVersion: UInt8, bodySize: Int) -> Data {
        var data = Data(capacity: 10)
        data.append(contentsOf: [0x49, 0x44, 0x33]) // "ID3"
        data.append(majorVersion)
        data.append(0x00) // minor version
        data.append(0x00) // flags
        data.append(contentsOf: encodeSyncSafeInt(bodySize))
        return data
    }

    private func buildAPICFrame(imageData: Data, mimeType: String, id3Version: UInt8) -> Data {
        var payload = Data()
        payload.append(0x00) // Text encoding: ISO-8859-1
        payload.append(contentsOf: mimeType.utf8)
        payload.append(0x00) // Null terminator for MIME type
        payload.append(0x03) // Picture type: Front Cover
        payload.append(0x00) // Empty description + null terminator
        payload.append(imageData)

        var frame = Data(capacity: 10 + payload.count)
        frame.append(contentsOf: "APIC".utf8)
        if id3Version == 4 {
            frame.append(contentsOf: encodeSyncSafeInt(payload.count))
        } else {
            frame.append(contentsOf: encodeBigEndianUInt32(payload.count))
        }
        frame.append(contentsOf: [0x00, 0x00]) // flags
        frame.append(payload)
        return frame
    }

    private func buildTextFrame(id: String, text: String) -> Data {
        var payload = Data()
        // Use UTF-16 with BOM for ID3v2.3 full Unicode (CJK) compatibility
        payload.append(0x01)
        payload.append(contentsOf: [0xFF, 0xFE]) // UTF-16LE BOM
        if let encoded = text.data(using: .utf16LittleEndian) {
            payload.append(encoded)
        }

        var frame = Data(capacity: 10 + payload.count)
        frame.append(contentsOf: id.utf8)
        frame.append(contentsOf: encodeBigEndianUInt32(payload.count))
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(payload)
        return frame
    }

    private func buildFreshTagBody(title: String?, artist: String?, album: String?, apicFrame: Data) -> Data {
        var body = Data()
        if let title, !title.isEmpty { body.append(buildTextFrame(id: "TIT2", text: title)) }
        if let artist, !artist.isEmpty { body.append(buildTextFrame(id: "TPE1", text: artist)) }
        if let album, !album.isEmpty { body.append(buildTextFrame(id: "TALB", text: album)) }
        body.append(apicFrame)
        body.append(Data(repeating: 0, count: 256))
        return body
    }

    // MARK: - Decoding Helpers

    private func decodeTextFrame(_ data: Data) -> String? {
        guard data.count >= 2 else { return nil }
        let encoding = data[0]
        let content = data.subdata(in: 1..<data.count)

        let raw: String?
        switch encoding {
        case 0x00:
            raw = String(data: content, encoding: .isoLatin1)
        case 0x01:
            raw = String(data: content, encoding: .utf16)
        case 0x02:
            raw = String(data: content, encoding: .utf16BigEndian)
        case 0x03:
            raw = String(data: content, encoding: .utf8)
        default:
            raw = String(data: content, encoding: .utf8) ?? String(data: content, encoding: .isoLatin1)
        }

        let cleaned = raw?.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
        return (cleaned?.isEmpty == false) ? cleaned : nil
    }

    private func parseAPICFrame(_ data: Data) -> (mime: String, data: Data)? {
        guard data.count > 4 else { return nil }
        let encoding = data[0]
        var idx = 1

        // Read null-terminated MIME type
        let mimeStart = idx
        while idx < data.count && data[idx] != 0 {
            idx += 1
        }
        let mime = String(data: data.subdata(in: mimeStart..<idx), encoding: .ascii) ?? "image/jpeg"
        idx += 1 // skip null

        // Skip picture type byte
        guard idx < data.count else { return nil }
        idx += 1

        // Skip null-terminated description (2-byte null for UTF-16)
        if encoding == 0x01 || encoding == 0x02 {
            while idx + 1 < data.count {
                if data[idx] == 0 && data[idx + 1] == 0 {
                    idx += 2
                    break
                }
                idx += 2
            }
        } else {
            while idx < data.count {
                if data[idx] == 0 {
                    idx += 1
                    break
                }
                idx += 1
            }
        }

        guard idx < data.count else { return nil }
        return (mime, data.subdata(in: idx..<data.count))
    }

    private func parsePICv22Frame(_ data: Data) -> (mime: String, data: Data)? {
        guard data.count > 6 else { return nil }
        let encoding = data[0]
        let format = String(data: data.subdata(in: 1..<4), encoding: .ascii)?.uppercased() ?? "JPG"
        let mime = format == "PNG" ? "image/png" : "image/jpeg"
        var idx = 5 // after picture type

        if encoding == 0x01 || encoding == 0x02 {
            while idx + 1 < data.count {
                if data[idx] == 0 && data[idx + 1] == 0 { idx += 2; break }
                idx += 2
            }
        } else {
            while idx < data.count {
                if data[idx] == 0 { idx += 1; break }
                idx += 1
            }
        }

        guard idx < data.count else { return nil }
        return (mime, data.subdata(in: idx..<data.count))
    }

    private func decodeID3v1String(_ data: Data) -> String {
        let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return str.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
    }

    private func removeUnsynchronisation(_ data: Data) -> Data {
        var out = Data(capacity: data.count)
        var i = 0
        while i < data.count {
            out.append(data[i])
            if data[i] == 0xFF && i + 1 < data.count && data[i + 1] == 0x00 {
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private func decodeSyncSafeInt(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Int {
        return (Int(b0 & 0x7F) << 21) | (Int(b1 & 0x7F) << 14) | (Int(b2 & 0x7F) << 7) | Int(b3 & 0x7F)
    }

    private func encodeSyncSafeInt(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ]
    }

    private func decodeBigEndianUInt32(_ data: Data, at offset: Int) -> Int {
        (Int(data[offset]) << 24)
            | (Int(data[offset + 1]) << 16)
            | (Int(data[offset + 2]) << 8)
            | Int(data[offset + 3])
    }

    private func encodeBigEndianUInt32(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
    }
}
