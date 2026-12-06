import Foundation

public enum ProviderError: LocalizedError, Sendable {
    case missingCredentials(CoverSource)
    case rateLimited(retryAfter: TimeInterval)
    case networkFailure(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingCredentials(let source):
            return "\(source.rawValue) 尚未配置 API 凭证"
        case .rateLimited(let seconds):
            return "触发 API 限流，将在 \(Int(seconds))s 后重试"
        case .networkFailure(let message):
            return "网络请求失败: \(message)"
        case .invalidResponse:
            return "服务器返回了无效的数据格式"
        }
    }
}

/// Shared URLSession wrapper with request timeout, exponential backoff, and HTTP 429 Retry-After handling.
public actor NetworkClient {
    public static let shared = NetworkClient()

    private let session: URLSession

    public init(timeout: TimeInterval = 12) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .returnCacheDataElseLoad
        self.session = URLSession(configuration: config)
    }

    public func fetchData(for request: URLRequest, maxRetries: Int = 2) async throws -> Data {
        var attempt = 0
        var lastError: Error = ProviderError.invalidResponse

        while attempt <= maxRetries {
            if Task.isCancelled { throw CancellationError() }
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ProviderError.invalidResponse
                }

                if http.statusCode == 429 {
                    let retryAfter = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? Double(attempt + 1) * 1.5
                    if attempt < maxRetries {
                        try await Task.sleep(for: .seconds(min(retryAfter, 8.0)))
                        attempt += 1
                        continue
                    }
                    throw ProviderError.rateLimited(retryAfter: retryAfter)
                }

                if (500...599).contains(http.statusCode) {
                    if attempt < maxRetries {
                        try await Task.sleep(for: .milliseconds(400 * (attempt + 1)))
                        attempt += 1
                        continue
                    }
                    throw ProviderError.networkFailure("HTTP \(http.statusCode)")
                }

                guard (200...299).contains(http.statusCode) else {
                    throw ProviderError.networkFailure("HTTP \(http.statusCode)")
                }

                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt < maxRetries {
                    try? await Task.sleep(for: .milliseconds(350 * (attempt + 1)))
                    attempt += 1
                } else {
                    break
                }
            }
        }

        throw lastError
    }
}

/// Common protocol for all cover art data sources.
public protocol CoverProvider: Sendable {
    var source: CoverSource { get }
    func search(query: TrackQuery, limit: Int) async throws -> [CoverCandidate]
}
