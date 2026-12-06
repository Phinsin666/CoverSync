import CoreGraphics
import Foundation
import ImageIO

/// Computes 64-bit Discrete Cosine Transform (DCT) Perceptual Hashes (pHash) for album artwork.
/// Used as a visual fallback when filename/ID3 text matching is ambiguous.
public enum PerceptualHash {
    private static let dctSize = 32
    private static let lowFreqSize = 8

    /// Precomputed 32x32 DCT-II cosine matrix for fast O(N^2) separable 2D DCT.
    private static let cosineTable: [[Double]] = {
        let n = dctSize
        return (0..<n).map { u in
            let alpha = (u == 0) ? sqrt(1.0 / Double(n)) : sqrt(2.0 / Double(n))
            return (0..<n).map { x in
                alpha * cos(Double.pi * (2.0 * Double(x) + 1.0) * Double(u) / (2.0 * Double(n)))
            }
        }
    }()

    /// Computes a 64-bit perceptual hash from raw encoded image data (JPEG/PNG/WebP).
    public static func compute(from imageData: Data) -> UInt64? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
                return nil
            }
            // Downsample directly via ImageIO to avoid allocating full-resolution bitmaps
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: dctSize * 2,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: false
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return compute(from: thumbnail)
        }
    }

    /// Computes a 64-bit perceptual hash from a `CGImage`.
    public static func compute(from image: CGImage) -> UInt64? {
        let n = dctSize
        var pixels = [UInt8](repeating: 0, count: n * n)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: n,
            height: n,
            bitsPerComponent: 8,
            bytesPerRow: n,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))

        // Convert to Double matrix
        var matrix = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for y in 0..<n {
            for x in 0..<n {
                matrix[y][x] = Double(pixels[y * n + x])
            }
        }

        // Separable 2D DCT: first transform rows, then columns
        var rowTransformed = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for y in 0..<n {
            for u in 0..<lowFreqSize {
                var sum = 0.0
                for x in 0..<n {
                    sum += matrix[y][x] * cosineTable[u][x]
                }
                rowTransformed[y][u] = sum
            }
        }

        var dctLow = [Double]()
        dctLow.reserveCapacity(lowFreqSize * lowFreqSize)
        for v in 0..<lowFreqSize {
            for u in 0..<lowFreqSize {
                var sum = 0.0
                for y in 0..<n {
                    sum += rowTransformed[y][u] * cosineTable[v][y]
                }
                dctLow.append(sum)
            }
        }

        // Compute median excluding DC component (index 0) for lighting/brightness invariance
        let acComponents = Array(dctLow.dropFirst())
        let sortedAC = acComponents.sorted()
        let median = sortedAC[sortedAC.count / 2]

        var hash: UInt64 = 0
        for (i, value) in dctLow.enumerated() {
            if value > median {
                hash |= (1 << UInt64(i))
            }
        }
        return hash
    }

    /// Hamming distance between two 64-bit hashes (0 = identical, 64 = completely different).
    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// Normalized visual similarity in [0.0, 1.0]. Values >= 0.80 strongly indicate the same cover art.
    public static func similarity(_ a: UInt64, _ b: UInt64) -> Double {
        let dist = hammingDistance(a, b)
        return max(0.0, 1.0 - (Double(dist) / 64.0))
    }
}
