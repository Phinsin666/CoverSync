import Foundation

/// Scores and ranks candidate covers using hybrid text similarity, version awareness,
/// and 2D DCT Perceptual Hash (pHash) visual fallback.
public struct TrackMatcher: Sendable {
    private let imageProcessor = CoverImageProcessor()

    public init() {}

    /// Computes a text + version similarity score in [0.0, 1.0].
    public func scoreTextMatch(query: TrackQuery, candidate: CoverCandidate) -> Double {
        let qTitle = TrackQueryParser.normalizeForComparison(query.title)
        let cTitle = TrackQueryParser.normalizeForComparison(candidate.title)
        let titleSim = combinedStringSimilarity(qTitle, cTitle)

        let qArtist = TrackQueryParser.normalizeForComparison(query.artist)
        let cArtist = TrackQueryParser.normalizeForComparison(candidate.artist)
        let artistSim: Double
        if qArtist.isEmpty {
            artistSim = 0.65 // neutral when local artist is unknown
        } else {
            artistSim = combinedStringSimilarity(qArtist, cArtist)
        }

        let qAlbum = TrackQueryParser.normalizeForComparison(query.album)
        let cAlbum = TrackQueryParser.normalizeForComparison(candidate.album)
        let albumSim: Double
        if qAlbum.isEmpty || cAlbum.isEmpty {
            albumSim = titleSim
        } else {
            albumSim = combinedStringSimilarity(qAlbum, cAlbum)
        }

        // Weighted base score
        var score = 0.50 * titleSim + 0.35 * artistSim + 0.15 * albumSim

        // Version consistency adjustment (Remix / Live / Acoustic / etc.)
        let candidateVersions = TrackQueryParser.detectVersions(in: "\(candidate.title) \(candidate.album)")
        if query.versions.isEmpty && !candidateVersions.isEmpty {
            // Local track appears to be original studio version, candidate is Remix/Live/etc.
            let nonRemasterDiff = candidateVersions.subtracting([.remastered])
            if !nonRemasterDiff.isEmpty {
                score -= 0.22
            }
        } else if !query.versions.isEmpty {
            if !query.versions.intersection(candidateVersions).isEmpty {
                score += 0.10 // version matches!
            } else {
                score -= 0.20 // local is Remix/Live, candidate is studio
            }
        }

        return min(1.0, max(0.0, score))
    }

    /// Combines text score, optional pHash visual similarity, and visual quality score into final rank.
    public func computeFinalScore(
        textScore: Double,
        pHashSimilarity: Double?,
        visualQualityScore: Double?
    ) -> Double {
        let quality = visualQualityScore ?? 0.75

        if let pHashSim = pHashSimilarity {
            // When exact text match is uncertain (< 0.82), give pHash strong weight to recover exact album art
            if textScore < 0.82 {
                return min(1.0, 0.42 * textScore + 0.48 * pHashSim + 0.10 * quality)
            } else {
                return min(1.0, 0.65 * textScore + 0.25 * pHashSim + 0.10 * quality)
            }
        } else {
            return min(1.0, 0.85 * textScore + 0.15 * quality)
        }
    }

    /// Hybrid token Jaccard + normalized Levenshtein similarity.
    public func combinedStringSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty && b.isEmpty { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }
        if a == b { return 1.0 }

        // Containment boost (e.g., "Blinding Lights" inside "Blinding Lights (Album Version)")
        let containment: Double
        if a.contains(b) || b.contains(a) {
            let shorter = Double(min(a.count, b.count))
            let longer = Double(max(a.count, b.count))
            containment = 0.78 + 0.22 * (shorter / max(1.0, longer))
        } else {
            containment = 0.0
        }

        let lev = levenshteinSimilarity(a, b)
        let jaccard = tokenJaccard(a, b)
        return max(containment, 0.55 * lev + 0.45 * jaccard)
    }

    public func levenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let s1 = Array(a)
        let s2 = Array(b)
        let m = s1.count
        let n = s2.count
        if m == 0 || n == 0 { return 0.0 }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = s1[i - 1] == s2[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }

        let distance = prev[n]
        return max(0.0, 1.0 - Double(distance) / Double(max(m, n)))
    }

    private func tokenJaccard(_ a: String, _ b: String) -> Double {
        let setA = Set(a.split(separator: " ").map(String.init))
        let setB = Set(b.split(separator: " ").map(String.init))
        let union = setA.union(setB).count
        guard union > 0 else { return 0.0 }
        return Double(setA.intersection(setB).count) / Double(union)
    }
}
