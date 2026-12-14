import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct WebSearchResult: Sendable, Equatable {
    public let title: String
    public let url: URL
    public let snippet: String
}

public struct CatalogEntry: Sendable, Equatable {
    public let name: String
    public let description: String
    public let version: String?
    public let website: URL?
}

public enum ChatToolsError: Error, Equatable, LocalizedError {
    case invalidQuery, missingSearchKey, invalidResponse, responseTooLarge, invalidPayload, networkUnavailable, transportUnavailable
    case httpStatus(Int)
    public var errorDescription: String? {
        switch self {
        case .invalidQuery: "Введите поисковый запрос от 1 до 256 символов."
        case .missingSearchKey: "Укажите действительный ключ Brave Search."
        case .invalidResponse, .invalidPayload: "Сервис поиска вернул неожиданный ответ."
        case .responseTooLarge: "Ответ сервиса поиска слишком большой."
        case .networkUnavailable: "Не удалось соединиться с сервисом поиска."
        case .transportUnavailable: "Поиск недоступен в этом окружении."
        case .httpStatus(let status): "Сервис поиска вернул ошибку HTTP \(status)."
        }
    }
}

public struct ChatTools: Sendable {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let fetch: Fetch
    private static let bytesLimit = 512 * 1024

    public init() { self.fetch = { try await Self.networkFetch($0) } }
    init(fetch: @escaping Fetch) { self.fetch = fetch }

    public func webSearch(_ query: String, apiKey: String) async throws -> [WebSearchResult] {
        let query = try validated(query)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 512, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ChatToolsError.missingSearchKey }
        var request = try makeRequest(host: "api.search.brave.com", path: "/res/v1/web/search", query: [
            .init(name: "q", value: query), .init(name: "count", value: "8"),
            .init(name: "safesearch", value: "moderate"), .init(name: "text_decorations", value: "false")
        ])
        request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        let payload = try await decode(BravePayload.self, request)
        return (payload.web?.results ?? []).prefix(8).compactMap { item in
            guard let url = Self.safeDisplayURL(item.url) else { return nil }
            return WebSearchResult(title: String(item.title.prefix(180)), url: url, snippet: String((item.description ?? "").prefix(500)))
        }
    }

    public func searchCatalog(_ query: String) async throws -> [CatalogEntry] {
        let query = try validated(query)
        let request = try makeRequest(host: "registry.modelcontextprotocol.io", path: "/v0.1/servers", query: [
            .init(name: "search", value: query), .init(name: "limit", value: "12"), .init(name: "version", value: "latest")
        ])
        let payload = try await decode(CatalogPayload.self, request)
        return payload.servers.prefix(12).map { entry in
            let server = entry.server
            return CatalogEntry(name: String(server.name.prefix(150)), description: String((server.description ?? "").prefix(600)), version: server.version.map { String($0.prefix(100)) }, website: Self.safeDisplayURL(server.websiteUrl) ?? Self.safeDisplayURL(server.repository?.url))
        }
    }

    private func validated(_ query: String) throws -> String {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 1024, text.count <= 256, text.split(whereSeparator: { $0.isWhitespace }).count <= 64 else { throw ChatToolsError.invalidQuery }
        return text
    }

    private func makeRequest(host: String, path: String, query: [URLQueryItem]) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = host; parts.path = path
        parts.queryItems = query
        guard let url = parts.url else { throw ChatToolsError.invalidQuery }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func decode<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        let response: (Data, HTTPURLResponse)
        do { response = try await fetch(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as ChatToolsError { throw error }
        catch { throw ChatToolsError.networkUnavailable }
        try Task.checkCancellation()
        guard (200..<300).contains(response.1.statusCode) else { throw ChatToolsError.httpStatus(response.1.statusCode) }
        guard response.0.count <= Self.bytesLimit else { throw ChatToolsError.responseTooLarge }
        guard let payload = try? JSONDecoder().decode(type, from: response.0) else { throw ChatToolsError.invalidPayload }
        return payload
    }

    private static func safeDisplayURL(_ value: String?) -> URL? {
        guard let value, value.utf8.count <= 2048, let url = URLComponents(string: value),
              url.scheme?.lowercased() == "https", let host = url.host, host.contains("."),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        return url.url
    }

    private static func networkFetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #if canImport(Darwin)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil; config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: RejectToolRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw ChatToolsError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw ChatToolsError.httpStatus(response.statusCode) }
        guard response.expectedContentLength <= Int64(bytesLimit) else { throw ChatToolsError.responseTooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < bytesLimit else { throw ChatToolsError.responseTooLarge }
            data.append(byte)
        }
        return (data, response)
        #else
        throw ChatToolsError.transportUnavailable
        #endif
    }
}
#if canImport(Darwin)
private final class RejectToolRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif

private struct BravePayload: Decodable {
    struct Web: Decodable {
        struct Result: Decodable { let title: String; let url: String; let description: String? }
        let results: [Result]
    }
    let web: Web?
}
private struct CatalogPayload: Decodable {
    struct Entry: Decodable {
        struct Server: Decodable {
            struct Repository: Decodable { let url: String? }
            let name: String
            let description: String?
            let version: String?
            let websiteUrl: String?
            let repository: Repository?
        }
        let server: Server
    }
    let servers: [Entry]
}

