import CoreGraphics
import CoverSyncCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct CoverSyncVerify {
    static func main() throws {
        print("Running CoverSyncCore verification suite...")

        // 1. Irregular filename parsing
        let url = URL(fileURLWithPath: "/tmp/01. 周杰伦 - 晴天 [FLAC] (320kbps).mp3")
        let query = TrackQueryParser.parse(fileURL: url, metadata: ID3Metadata())
        precondition(query.artist == "周杰伦", "Expected artist 周杰伦, got \(query.artist)")
        precondition(query.title == "晴天", "Expected title 晴天, got \(query.title)")
        precondition(query.versions.isEmpty, "Expected no version tags")
        print("  [PASS] Filename parsing & noise stripping")

        // 2. Version-aware matching (Studio vs Remix)
        let matcher = TrackMatcher()
        let studioQuery = TrackQuery(title: "Blinding Lights", artist: "The Weeknd", album: "After Hours", versions: [])
        let studioCandidate = CoverCandidate(
            source: .spotify,
            title: "Blinding Lights",
            artist: "The Weeknd",
            album: "After Hours",
            imageURL: URL(string: "https://example.com/studio.jpg")!
        )
        let remixCandidate = CoverCandidate(
            source: .spotify,
            title: "Blinding Lights (Major Lazer Remix)",
            artist: "The Weeknd",
            album: "Blinding Lights (Remix)",
            imageURL: URL(string: "https://example.com/remix.jpg")!
        )
        let studioScore = matcher.scoreTextMatch(query: studioQuery, candidate: studioCandidate)
        let remixScore = matcher.scoreTextMatch(query: studioQuery, candidate: remixCandidate)
        precondition(studioScore > remixScore + 0.15, "Studio score \(studioScore) should beat remix \(remixScore)")
        print(String(format: "  [PASS] Version-aware matching (Studio: %.2f vs Remix: %.2f)", studioScore, remixScore))

        // 3. 2D DCT Perceptual Hash (pHash)
        let imgLarge = try makeGradientJPEG(width: 800, height: 800)
        let imgSmall = try makeGradientJPEG(width: 200, height: 200)
        let imgDifferent = try makeCheckerboardJPEG(width: 600, height: 600)
        guard let h1 = PerceptualHash.compute(from: imgLarge),
              let h2 = PerceptualHash.compute(from: imgSmall),
              let h3 = PerceptualHash.compute(from: imgDifferent) else {
            fatalError("pHash computation returned nil")
        }
        let sameSim = PerceptualHash.similarity(h1, h2)
        let diffSim = PerceptualHash.similarity(h1, h3)
        precondition(sameSim >= 0.90 && sameSim > diffSim, "pHash similarity check failed: same=\(sameSim), diff=\(diffSim)")
        print(String(format: "  [PASS] 2D DCT pHash similarity (Same resized: %.2f vs Different: %.2f)", sameSim, diffSim))

        // 4. CoverImageProcessor 1:1 + ID3v2.3 APIC write/read round-trip
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("coversync_verify_\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let fakeAudio = Data([0xFF, 0xFB, 0x90, 0x00] + Array(repeating: UInt8(0xAA), count: 256))
        try fakeAudio.write(to: tempURL)

        let rawCover = try makeGradientJPEG(width: 720, height: 640)
        let processor = CoverImageProcessor()
        let processed = try processor.process(rawData: rawCover, minResolution: 500, targetSize: 640, trimBorders: false)
        precondition(processed.width == 640 && processed.height == 640, "Expected 640x640 square cover")

        let handler = ID3TagHandler()
        try handler.writeCoverArt(imageData: processed.jpegData, mimeType: "image/jpeg", to: tempURL)
        let readBack = try handler.readMetadata(from: tempURL)
        precondition(readBack.hasID3v2Tag && readBack.id3MajorVersion == 3, "Expected ID3v2.3 tag")
        precondition(readBack.embeddedCoverMimeType == "image/jpeg", "Expected image/jpeg MIME")
        precondition(readBack.embeddedCoverData == processed.jpegData, "Embedded APIC bytes mismatch")
        let finalFileData = try Data(contentsOf: tempURL)
        precondition(finalFileData.suffix(fakeAudio.count) == fakeAudio, "Audio payload was modified")
        print("  [PASS] 1:1 CoverImageProcessor & ID3v2.3 APIC atomic write/read round-trip")

        print("All 4 verification checks passed!")
    }

    private static func makeGradientJPEG(width: Int, height: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                bytes[idx] = UInt8((x * 255) / max(1, width - 1))
                bytes[idx + 1] = UInt8((y * 255) / max(1, height - 1))
                bytes[idx + 2] = 60
                bytes[idx + 3] = 255
            }
        }
        return try encodeRGBA(bytes, width: width, height: height)
    }

    private static func makeCheckerboardJPEG(width: Int, height: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let isLight = ((x / 40) + (y / 40)) % 2 == 0
                bytes[idx] = isLight ? 245 : 20
                bytes[idx + 1] = isLight ? 245 : 20
                bytes[idx + 2] = isLight ? 40 : 210
                bytes[idx + 3] = 255
            }
        }
        return try encodeRGBA(bytes, width: width, height: height)
    }

    private static func encodeRGBA(_ bytes: [UInt8], width: Int, height: Int) throws -> Data {
        var mutable = bytes
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &mutable,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImg = ctx.makeImage() else {
            throw CoverImageError.encodingFailed
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CoverImageError.encodingFailed
        }
        CGImageDestinationAddImage(dest, cgImg, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }
}
