import CoreGraphics
@testable import CoverSyncCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class CoverSyncCoreTests: XCTestCase {

    func testFilenameParsing() {
        let url = URL(fileURLWithPath: "/tmp/01. 周杰伦 - 晴天 [FLAC] (320kbps).mp3")
        let query = TrackQueryParser.parse(fileURL: url, metadata: ID3Metadata())
        XCTAssertEqual(query.artist, "周杰伦")
        XCTAssertEqual(query.title, "晴天")
        XCTAssertTrue(query.versions.isEmpty)
    }

    func testVersionAwareMatching() {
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
        XCTAssertGreaterThan(studioScore, remixScore + 0.15)
    }

    func testPerceptualHashSimilarity() throws {
        let imgLarge = try makeGradientJPEG(width: 800, height: 800, invert: false)
        let imgSmall = try makeGradientJPEG(width: 200, height: 200, invert: false)
        let imgDifferent = try makeCheckerboardJPEG(width: 600, height: 600)

        let h1 = try XCTUnwrap(PerceptualHash.compute(from: imgLarge))
        let h2 = try XCTUnwrap(PerceptualHash.compute(from: imgSmall))
        let h3 = try XCTUnwrap(PerceptualHash.compute(from: imgDifferent))

        let sameSim = PerceptualHash.similarity(h1, h2)
        let diffSim = PerceptualHash.similarity(h1, h3)

        XCTAssertGreaterThanOrEqual(sameSim, 0.90)
        XCTAssertGreaterThan(sameSim, diffSim)
    }

    func testID3WriteAndReadRoundTrip() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("coversync_test_\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Create a synthetic MP3 with fake audio frame bytes
        let fakeAudio = Data([0xFF, 0xFB, 0x90, 0x00] + Array(repeating: UInt8(0xAA), count: 256))
        try fakeAudio.write(to: tempURL)

        let rawCover = try makeGradientJPEG(width: 720, height: 640, invert: false)
        let processor = CoverImageProcessor()
        let processed = try processor.process(rawData: rawCover, minResolution: 500, targetSize: 640, trimBorders: false)
        XCTAssertEqual(processed.width, 640)
        XCTAssertEqual(processed.height, 640)

        let handler = ID3TagHandler()
        try handler.writeCoverArt(imageData: processed.jpegData, mimeType: "image/jpeg", to: tempURL)

        let readBack = try handler.readMetadata(from: tempURL)
        XCTAssertTrue(readBack.hasID3v2Tag)
        XCTAssertEqual(readBack.id3MajorVersion, 3)
        XCTAssertEqual(readBack.embeddedCoverMimeType, "image/jpeg")
        XCTAssertEqual(readBack.embeddedCoverData, processed.jpegData)

        // Ensure original audio payload is intact at the tail of the file
        let finalFileData = try Data(contentsOf: tempURL)
        XCTAssertEqual(finalFileData.suffix(fakeAudio.count), fakeAudio)
    }

    // MARK: - Synthetic Image Helpers

    private func makeGradientJPEG(width: Int, height: Int, invert: Bool) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let r = UInt8((x * 255) / max(1, width - 1))
                let g = UInt8((y * 255) / max(1, height - 1))
                let b: UInt8 = invert ? 220 : 60
                bytes[idx] = invert ? (255 - r) : r
                bytes[idx + 1] = g
                bytes[idx + 2] = b
                bytes[idx + 3] = 255
            }
        }
        return try encodeRGBA(bytes, width: width, height: height)
    }

    private func makeCheckerboardJPEG(width: Int, height: Int) throws -> Data {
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

    private func encodeRGBA(_ bytes: [UInt8], width: Int, height: Int) throws -> Data {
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
