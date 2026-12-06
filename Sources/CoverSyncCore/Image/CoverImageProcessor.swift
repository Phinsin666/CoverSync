import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ProcessedCover: Sendable {
    public let jpegData: Data
    public let width: Int
    public let height: Int
    public let visualQualityScore: Double
    public let pHash: UInt64?
}

public enum CoverImageError: LocalizedError, Sendable {
    case invalidImageData
    case aspectRatioOutOfBounds(Double)
    case resolutionTooLow(Int, Int)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidImageData:
            return "无法解码封面图片"
        case .aspectRatioOutOfBounds(let ratio):
            return String(format: "封面长宽比不符合 1:1 规范 (%.2f)", ratio)
        case .resolutionTooLow(let w, let h):
            return "封面分辨率过低 (\(w)×\(h))"
        case .encodingFailed:
            return "封面 JPEG 编码失败"
        }
    }
}

/// Enforces Spotify-style cover art standards:
/// - 1:1 square aspect ratio (with optional solid-border trimming & safe center-crop)
/// - High resolution (configurable minimum & target output size)
/// - Vibrant color evaluation (Hasler–Süsstrunk colorfulness metric)
/// - Memory-safe ImageIO processing inside `autoreleasepool`
public struct CoverImageProcessor: Sendable {
    public init() {}

    /// Evaluates and normalizes raw cover art bytes into a crisp Spotify-style 1:1 JPEG.
    public func process(
        rawData: Data,
        minResolution: Int = 500,
        targetSize: Int = 1000,
        trimBorders: Bool = true
    ) throws -> ProcessedCover {
        try autoreleasepool {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithData(rawData as CFData, sourceOptions as CFDictionary),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary) else {
                throw CoverImageError.invalidImageData
            }

            var workingImage = cgImage

            if trimBorders, let trimmed = trimSolidBorders(workingImage) {
                workingImage = trimmed
            }

            let w = workingImage.width
            let h = workingImage.height
            let aspectRatio = Double(max(w, h)) / Double(max(1, min(w, h)))

            // Reject wide banners or tall posters (> 1.35:1)
            if aspectRatio > 1.35 {
                throw CoverImageError.aspectRatioOutOfBounds(aspectRatio)
            }

            // Center-crop minor deviations to exact 1:1 square
            if w != h {
                let side = min(w, h)
                let cropRect = CGRect(
                    x: (w - side) / 2,
                    y: (h - side) / 2,
                    width: side,
                    height: side
                )
                if let cropped = workingImage.cropping(to: cropRect) {
                    workingImage = cropped
                }
            }

            let finalSide = min(workingImage.width, workingImage.height)
            if finalSide < minResolution {
                throw CoverImageError.resolutionTooLow(workingImage.width, workingImage.height)
            }

            // Resize down if larger than targetSize (never upscale blurry images)
            let outputSide = min(finalSide, max(minResolution, targetSize))
            if workingImage.width != outputSide || workingImage.height != outputSide {
                if let resized = resizeSquare(workingImage, side: outputSide) {
                    workingImage = resized
                }
            }

            let colorfulness = computeColorfulnessScore(workingImage)
            let resScore = min(1.0, Double(finalSide) / 1000.0)
            let visualQualityScore = min(1.0, 0.65 * resScore + 0.35 * colorfulness)
            let pHash = PerceptualHash.compute(from: workingImage)

            guard let jpegData = encodeJPEG(workingImage, quality: 0.92) else {
                throw CoverImageError.encodingFailed
            }

            return ProcessedCover(
                jpegData: jpegData,
                width: workingImage.width,
                height: workingImage.height,
                visualQualityScore: visualQualityScore,
                pHash: pHash
            )
        }
    }

    /// Creates a memory-efficient downsampled CGImage thumbnail for SwiftUI lists.
    public static func makeThumbnail(from data: Data, maxPixelSize: Int = 160) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    // MARK: - Border Trimming

    /// Detects and trims uniform black/white/solid letterbox borders (up to 12% per edge).
    private func trimSolidBorders(_ image: CGImage) -> CGImage? {
        let sampleSize = 64
        var rgba = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &rgba,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let idx = (y * sampleSize + x) * 4
            return (Int(rgba[idx]), Int(rgba[idx + 1]), Int(rgba[idx + 2]))
        }

        let corner = pixel(0, 0)
        let threshold = 14
        let maxTrim = sampleSize / 8 // max 12.5% per edge

        func isUniformRow(_ y: Int) -> Bool {
            for x in 0..<sampleSize {
                let p = pixel(x, y)
                if abs(p.0 - corner.0) > threshold || abs(p.1 - corner.1) > threshold || abs(p.2 - corner.2) > threshold {
                    return false
                }
            }
            return true
        }

        func isUniformCol(_ x: Int) -> Bool {
            for y in 0..<sampleSize {
                let p = pixel(x, y)
                if abs(p.0 - corner.0) > threshold || abs(p.1 - corner.1) > threshold || abs(p.2 - corner.2) > threshold {
                    return false
                }
            }
            return true
        }

        var top = 0
        while top < maxTrim && isUniformRow(top) { top += 1 }
        var bottom = 0
        while bottom < maxTrim && isUniformRow(sampleSize - 1 - bottom) { bottom += 1 }
        var left = 0
        while left < maxTrim && isUniformCol(left) { left += 1 }
        var right = 0
        while right < maxTrim && isUniformCol(sampleSize - 1 - right) { right += 1 }

        // Only trim if a noticeable uniform border exists on opposite sides or all around
        guard (top > 1 && bottom > 1) || (left > 1 && right > 1) else {
            return nil
        }

        let scaleX = Double(image.width) / Double(sampleSize)
        let scaleY = Double(image.height) / Double(sampleSize)
        let cropX = Int(Double(left) * scaleX)
        let cropY = Int(Double(top) * scaleY)
        let cropW = image.width - Int(Double(left + right) * scaleX)
        let cropH = image.height - Int(Double(top + bottom) * scaleY)

        guard cropW > 100, cropH > 100 else { return nil }
        return image.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH))
    }

    // MARK: - Colorfulness (Hasler–Süsstrunk)

    private func computeColorfulnessScore(_ image: CGImage) -> Double {
        let size = 48
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &rgba,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0.5
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let count = Double(size * size)
        var rgValues = [Double]()
        var ybValues = [Double]()
        rgValues.reserveCapacity(size * size)
        ybValues.reserveCapacity(size * size)

        var rgSum = 0.0
        var ybSum = 0.0

        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = Double(rgba[i])
            let g = Double(rgba[i + 1])
            let b = Double(rgba[i + 2])
            let rg = r - g
            let yb = 0.5 * (r + g) - b
            rgValues.append(rg)
            ybValues.append(yb)
            rgSum += rg
            ybSum += yb
        }

        let rgMean = rgSum / count
        let ybMean = ybSum / count
        var rgVar = 0.0
        var ybVar = 0.0
        for i in 0..<rgValues.count {
            let drg = rgValues[i] - rgMean
            let dyb = ybValues[i] - ybMean
            rgVar += drg * drg
            ybVar += dyb * dyb
        }

        let stdRoot = sqrt((rgVar / count) + (ybVar / count))
        let meanRoot = sqrt(rgMean * rgMean + ybMean * ybMean)
        let metric = stdRoot + 0.3 * meanRoot

        // Typical vibrant album covers score 35..95; normalize gently into [0.3, 1.0]
        return min(1.0, max(0.3, metric / 75.0))
    }

    // MARK: - Resize & JPEG Encode

    private func resizeSquare(_ image: CGImage, side: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }

    private func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
