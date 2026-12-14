import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

/// Templates are starting points, not an account's model entitlement list.
public enum ProviderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case openAI, anthropic, gemini, deepSeek, kimi, custom
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic · Claude"
        case .gemini: "Google Gemini"
        case .deepSeek: "DeepSeek"
        case .kimi: "Moonshot · Kimi"
        case .custom: "OpenAI-compatible"
        }
    }

    public var defaultURL: String {
        switch self {
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .deepSeek: "https://api.deepseek.com/v1"
        case .kimi: "https://api.moonshot.ai/v1"
        case .custom: ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: "gpt-5-mini"
        case .anthropic: "claude-sonnet-4-6"
        case .gemini: "gemini-3.8-flash"
        case .deepSeek: "deepseek-flash"
        case .kimi: "kimi-k3.1-pro"
        case .custom: ""
        }
    }

    public var supportsReasoning: Bool { self != .custom }
    public var supportsWebSearch: Bool { self == .openAI || self == .gemini }
    public var supportsImages: Bool { self != .custom && self != .deepSeek }
}

public struct ProviderConfig: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var kind: ProviderKind
    public var name: String
    public var baseURL: String
    public var model: String

    public init(id: UUID = UUID(), kind: ProviderKind, name: String = "", baseURL: String = "", model: String = "") {
        self.id = id
        self.kind = kind
        self.name = name.isEmpty ? kind.title : name
        self.baseURL = baseURL.isEmpty ? kind.defaultURL : baseURL
        self.model = model.isEmpty ? kind.defaultModel : model
    }

    /// HTTPS only. Preset provider credentials must never follow a changed host.
    func checkedURL() throws -> URL {
        var value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.last == "/" { value.removeLast() }
        guard !value.isEmpty, value.utf8.count <= 2048,
              let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.query == nil, parts.fragment == nil, parts.user == nil, parts.password == nil,
              !parts.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              kind == .custom || value == kind.defaultURL,
              let url = parts.url else { throw ProviderFailure.endpoint }
        return url
    }

    var keyAccount: String {
        get throws { try kind.rawValue + "|" + checkedURL().absoluteString }
    }
}

public struct ChatImage: Codable, Sendable, Equatable {
    public let data: Data
    public let mimeType: String
    public init(data: Data, mimeType: String) { self.data = data; self.mimeType = mimeType }
}

public struct ChatTurn: Codable, Sendable, Equatable {
    public var role: String
    public var content: String
    public var images: [ChatImage]

    public init(role: String, content: String, images: [ChatImage] = []) {
        self.role = role
        self.content = content
        self.images = images
    }
}

public enum ProviderFailure: LocalizedError, Sendable, Equatable {
    case endpoint, missingKey, invalidModel, unsupported, fileLimit, badResponse, interrupted
    case refused, exceeded, keychain, noModels
    case http(Int, retrySeconds: Int?)

    public var errorDescription: String? {
        switch self {
        case .endpoint: "Проверь адрес API. Нужен HTTPS без параметров, логина и пароля."
        case .missingKey: "Добавь действующий ключ API в настройках провайдера."
        case .invalidModel: "Выбери модель или введи её идентификатор."
        case .unsupported: "Профиль не поддерживает этот режим или тип вложения."
        case .fileLimit: "Допустимо до 5 изображений PNG/JPEG общим размером до 20 МБ."
        case .badResponse: "Провайдер прислал неожиданный ответ. Проверь модель и формат API."
        case .interrupted: "Поток ответа прервался. Продолжить можно вручную."
        case .refused: "Провайдер не вернул ответ или отклонил запрос."
        case .exceeded: "Ответ достиг лимита. Попроси продолжить или сократи запрос."
        case .keychain: "Не удалось открыть защищённое хранилище. Проверь, разблокировано ли устройство."
        case .noModels: "Нет доступного списка моделей. Введи идентификатор вручную."
        case .http(let code, let delay):
            switch code {
            case 300...399: "Перенаправление заблокировано. Проверь конечный адрес API."
            case 401: "Ключ не принят. Проверь его в настройках провайдера."
            case 403: "Провайдер не разрешил доступ к этой модели или функции."
            case 404: "Проверь адрес API и идентификатор модели."
            case 400, 422: "Запрос отклонён. Проверь режимы модели и длину контекста."
            case 413: "Запрос слишком большой. Уменьши вложения или историю."
            case 429: delay.map { "Достигнут лимит запросов. Подожди \($0) с." } ?? "Достигнут лимит. Проверь квоту и баланс."
            case 500...599: "У провайдера временная ошибка (\(code)). Повтори позже."
            default: "Ошибка провайдера (HTTP \(code))."
            }
        }
    }
}

/// A device-only secret per profile and endpoint. Never encoded with the profile.
public enum APIKeyStore {
    #if canImport(Security)
    private static func profile(_ config: ProviderConfig) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ChatAi.Provider." + config.id.uuidString]
    }
    #endif

    public static func save(_ key: String, for config: ProviderConfig) throws {
        #if canImport(Security)
        let clean = try ProviderClient.checkedKey(key)
        var query = profile(config)
        query[kSecAttrAccount as String] = try config.keyAccount
        let attributes: [String: Any] = [
            kSecValueData as String: Data(clean.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw ProviderFailure.keychain }
        #else
        throw ProviderFailure.keychain
        #endif
    }

    public static func load(for config: ProviderConfig) throws -> String? {
        #if canImport(Security)
        var query = profile(config)
        query[kSecAttrAccount as String] = try config.keyAccount
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = value as? Data,
              let key = String(data: data, encoding: .utf8) else { throw ProviderFailure.keychain }
        return key
        #else
        throw ProviderFailure.keychain
        #endif
    }

    /// Delete only this binding, preserving a newly saved key when editing the endpoint.
    public static func delete(for config: ProviderConfig) throws {
        #if canImport(Security)
        var query = profile(config)
        query[kSecAttrAccount as String] = try config.keyAccount
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw ProviderFailure.keychain }
        #else
        throw ProviderFailure.keychain
        #endif
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private typealias JSONObject = [String: Any]

public enum ProviderClient {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 300
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    static func checkedKey(_ input: String) throws -> String {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 4096,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ProviderFailure.missingKey }
        return key
    }

    public static func validate(config: ProviderConfig) throws {
        _ = try config.checkedURL()
        let model = config.model
        guard !model.isEmpty, model.utf8.count <= 256,
              model.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ProviderFailure.invalidModel }
        if config.kind == .gemini {
            let valid = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
            guard model.rangeOfCharacter(from: valid.inverted) == nil, !model.hasPrefix(".") else {
                throw ProviderFailure.invalidModel
            }
        }
    }

    private static func authenticated(_ url: URL, kind: ProviderKind, key: String) throws -> URLRequest {
        let token = try checkedKey(key)
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch kind {
        case .anthropic:
            request.setValue(token, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            request.setValue(token, forHTTPHeaderField: "x-goog-api-key")
        default:
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw ProviderFailure.badResponse }
        guard (200...299).contains(http.statusCode) else {
            let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw ProviderFailure.http(http.statusCode, retrySeconds: wait.flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// Read-only catalog lookup. A custom endpoint may support chat but no models list.
    public static func models(config: ProviderConfig, apiKey: String) async throws -> [String] {
        let endpoint = try config.checkedURL().appendingPathComponent("models")
        var request = try authenticated(endpoint, kind: config.kind, key: apiKey)
        request.timeoutInterval = 20
        #if canImport(FoundationNetworking)
        let (data, response) = try await session.data(for: request)
        try check(response)
        #else
        let (bytes, response) = try await session.bytes(for: request)
        try check(response)
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_097_152 else { throw ProviderFailure.badResponse }
            data.append(byte)
        }
        #endif
        return try parseModels(data)
    }

    static func parseModels(_ data: Data) throws -> [String] {
        guard data.count <= 2_097_152,
              let result = try JSONSerialization.jsonObject(with: data) as? JSONObject,
              let items = (result["data"] ?? result["models"]) as? [JSONObject] else { throw ProviderFailure.noModels }
        let names: [String] = items.compactMap { candidate in
            if let methods = candidate["supportedGenerationMethods"] as? [String],
               !methods.contains("generateContent") { return nil }
            guard let id = (candidate["id"] ?? candidate["name"]) as? String,
                  !id.isEmpty, id.utf8.count <= 256 else { return nil }
            return id.hasPrefix("models/") ? String(id.dropFirst(7)) : id
        }
        guard !names.isEmpty else { throw ProviderFailure.noModels }
        return Set(names).sorted()
    }

    static func makeRequest(config: ProviderConfig, apiKey: String, messages: [ChatTurn],
                            reasoning: Bool, webSearch: Bool) throws -> URLRequest {
        try validate(config: config)
        let kind = config.kind
        guard (!webSearch || kind.supportsWebSearch), (!reasoning || kind.supportsReasoning),
              messages.contains(where: { $0.role == "user" }) else { throw ProviderFailure.unsupported }
        var imageBytes = 0, imageCount = 0, textBytes = 0
        for turn in messages {
            guard ["system", "user", "assistant"].contains(turn.role) else { throw ProviderFailure.unsupported }
            textBytes += turn.content.utf8.count
            guard textBytes <= 2_097_152 else { throw ProviderFailure.exceeded }
            for image in turn.images {
                imageCount += 1
                imageBytes += image.data.count
                guard kind.supportsImages, turn.role == "user" else { throw ProviderFailure.unsupported }
                guard ["image/png", "image/jpeg"].contains(image.mimeType), !image.data.isEmpty,
                      imageCount <= 5, imageBytes <= 20 * 1024 * 1024 else { throw ProviderFailure.fileLimit }
            }
        }
        let base = try config.checkedURL()
        let system = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n")
        let dialog = messages.filter { $0.role != "system" }
        let url: URL
        var body: JSONObject = ["model": config.model, "stream": true]
        switch kind {
        case .openAI:
            url = base.appendingPathComponent("responses")
            body["input"] = messages.map { message($0, kind: kind) }
            body["store"] = false
            body["max_output_tokens"] = 8192
            if reasoning { body["reasoning"] = ["effort": "high"] }
            if webSearch { body["tools"] = [["type": "web_search"]] }
        case .anthropic:
            url = base.appendingPathComponent("messages")
            if !system.isEmpty { body["system"] = system }
            body["messages"] = dialog.map { message($0, kind: kind) }
            body["max_tokens"] = 8192
            if reasoning {
                body["thinking"] = ["type": "adaptive"]
                body["output_config"] = ["effort": "high"]
            }
        case .gemini:
            let path = base.appendingPathComponent("models").appendingPathComponent(config.model + ":streamGenerateContent")
            url = path.appending(queryItems: [URLQueryItem(name: "alt", value: "sse")])
            var generation: JSONObject = ["maxOutputTokens": 8192]
            if reasoning {
                if config.model.hasPrefix("gemini-2.5") {
                    generation["thinkingConfig"] = ["thinkingBudget": 4096]
                } else {
                    generation["thinkingConfig"] = ["thinkingLevel": "HIGH"]
                }
            }
            body = ["contents": dialog.map { message($0, kind: kind) }, "generationConfig": generation]
            if !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
            if webSearch { body["tools"] = [["google_search": JSONObject()]] }
        case .deepSeek, .kimi, .custom:
            url = base.appendingPathComponent("chat").appendingPathComponent("completions")
            body["messages"] = messages.map { message($0, kind: kind) }
            body["max_tokens"] = 8192
            if kind == .kimi && config.model.hasPrefix("kimi-k3") {
                body["reasoning_effort"] = reasoning ? "high" : "low"
            } else if kind != .custom {
                body["thinking"] = ["type": reasoning ? "enabled" : "disabled"]
            }
        }
        var request = try authenticated(url, kind: kind, key: apiKey)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func message(_ turn: ChatTurn, kind: ProviderKind) -> JSONObject {
        if turn.images.isEmpty && kind != .gemini { return ["role": turn.role, "content": turn.content] }
        var parts: [JSONObject] = []
        if !turn.content.isEmpty {
            var text: JSONObject = ["text": turn.content]
            if kind != .gemini { text["type"] = kind == .openAI ? "input_text" : "text" }
            parts.append(text)
        }
        for image in turn.images {
            let data = image.data.base64EncodedString()
            let url = "data:\(image.mimeType);base64,\(data)"
            switch kind {
            case .gemini:
                parts.append(["inlineData": ["mimeType": image.mimeType, "data": data]])
            case .anthropic:
                parts.append(["type": "image", "source": ["type": "base64", "media_type": image.mimeType, "data": data]])
            case .openAI:
                parts.append(["type": "input_image", "image_url": url])
            default:
                parts.append(["type": "image_url", "image_url": ["url": url]])
            }
        }
        if kind == .gemini {
            return ["role": turn.role == "assistant" ? "model" : "user", "parts": parts]
        }
        return ["role": turn.role, "content": parts]
    }

    public static func stream(config: ProviderConfig, apiKey: String, messages: [ChatTurn],
                              reasoning: Bool = false, webSearch: Bool = false) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    try Task.checkCancellation()
                    let request = try makeRequest(config: config, apiKey: apiKey, messages: messages,
                                                  reasoning: reasoning, webSearch: webSearch)
                    try Task.checkCancellation()
                    #if canImport(FoundationNetworking)
                    // Corelibs Foundation does not yet offer URLSession.AsyncBytes.
                    let (bytes, response) = try await session.data(for: request)
                    #else
                    let (bytes, response) = try await session.bytes(for: request)
                    #endif
                    try check(response)
                    var decoder = ProviderStreamDecoder(kind: config.kind)
                    #if canImport(FoundationNetworking)
                    for byte in bytes {
                        try Task.checkCancellation()
                        if let delta = try decoder.feed(byte) { continuation.yield(delta) }
                        if decoder.finished { break }
                    }
                    #else
                    for try await byte in bytes {
                        try Task.checkCancellation()
                        if let delta = try decoder.feed(byte) { continuation.yield(delta) }
                        if decoder.finished { break }
                    }
                    #endif
                    try Task.checkCancellation()
                    let references = try decoder.end()
                    if !references.isEmpty { continuation.yield(references) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Task.isCancelled ? CancellationError() : error)
                }
            }
            continuation.onTermination = { @Sendable _ in worker.cancel() }
        }
    }
}

/// Byte-oriented SSE framing: fragment boundaries need not coincide with Unicode scalars.
/// Only text deltas and provider-declared source URLs reach the conversation.
struct ProviderStreamDecoder {
    private let kind: ProviderKind
    private var currentLine = Data()
    private var event = Data()
    private var skipLF = false
    private var references: [String] = []
    private var producedText = false
    private var byteCount = 0
    private(set) var finished = false

    init(kind: ProviderKind) { self.kind = kind }

    mutating func feed(_ byte: UInt8) throws -> String? {
        guard !finished else { return nil }
        byteCount += 1
        guard byteCount <= 16 * 1024 * 1024 else { throw ProviderFailure.exceeded }
        if skipLF {
            skipLF = false
            if byte == 10 { return nil }
        }
        if byte != 10 && byte != 13 {
            guard currentLine.count < 2_097_152 else { throw ProviderFailure.exceeded }
            currentLine.append(byte)
            return nil
        }
        skipLF = byte == 13
        if !currentLine.isEmpty {
            defer { currentLine.removeAll(keepingCapacity: true) }
            if currentLine.starts(with: [100, 97, 116, 97, 58]) { // data:
                var value = currentLine.dropFirst(5)
                if value.first == 32 { value = value.dropFirst() }
                if !event.isEmpty { event.append(10) }
                event.append(contentsOf: value)
                guard event.count <= 2_097_152 else { throw ProviderFailure.exceeded }
            }
            return nil
        }
        guard !event.isEmpty else { return nil }
        let payload = event
        event = Data()
        let delta = try decode(payload)
        if let delta, !delta.isEmpty { producedText = true; return delta }
        return nil
    }

    func end() throws -> String {
        guard finished else { throw ProviderFailure.interrupted }
        guard producedText else { throw ProviderFailure.refused }
        guard !references.isEmpty else { return "" }
        let links = references.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return "\n\nИсточники:\n" + links.joined(separator: "\n")
    }

    private mutating func addReference(_ raw: Any?) {
        guard let value = raw as? String, value.utf8.count <= 4096,
              let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil,
              !references.contains(url.absoluteString), references.count < 16 else { return }
        references.append(url.absoluteString)
    }

    private mutating func decode(_ payload: Data) throws -> String? {
        if payload == Data("[DONE]".utf8) {
            guard [.kimi, .deepSeek, .custom].contains(kind) else { throw ProviderFailure.interrupted }
            finished = true
            return nil
        }
        guard let object = (try? JSONSerialization.jsonObject(with: payload)) as? JSONObject else {
            throw ProviderFailure.badResponse
        }
        let type = object["type"] as? String
        if object["error"] != nil || type == "error" { throw ProviderFailure.refused }
        switch kind {
        case .openAI:
            switch type {
            case "response.output_text.delta", "response.refusal.delta": return object["delta"] as? String
            case "response.output_text.annotation.added":
                let annotation = object["annotation"] as? JSONObject
                if annotation?["type"] as? String == "url_citation" { addReference(annotation?["url"]) }
            case "response.completed":
                let response = object["response"] as? JSONObject
                for output in response?["output"] as? [JSONObject] ?? [] {
                    for content in output["content"] as? [JSONObject] ?? [] {
                        for item in content["annotations"] as? [JSONObject] ?? [] {
                            if item["type"] as? String == "url_citation" { addReference(item["url"]) }
                        }
                    }
                }
                finished = true
            case "response.failed": throw ProviderFailure.refused
            case "response.incomplete": throw ProviderFailure.interrupted
            default: break
            }
        case .anthropic:
            let delta = object["delta"] as? JSONObject
            if type == "content_block_delta", delta?["type"] as? String == "text_delta" {
                return delta?["text"] as? String
            }
            if type == "message_delta", let reason = delta?["stop_reason"] as? String {
                switch reason {
                case "max_tokens", "model_context_window_exceeded": throw ProviderFailure.exceeded
                case "tool_use": throw ProviderFailure.unsupported
                case "end_turn", "stop_sequence": break
                default: throw ProviderFailure.interrupted
                }
            }
            if type == "message_stop" { finished = true }
        case .gemini:
            if (object["promptFeedback"] as? JSONObject)?["blockReason"] != nil { throw ProviderFailure.refused }
            guard let candidate = (object["candidates"] as? [JSONObject])?.first else { return nil }
            let grounding = candidate["groundingMetadata"] as? JSONObject
            for chunk in grounding?["groundingChunks"] as? [JSONObject] ?? [] {
                addReference((chunk["web"] as? JSONObject)?["uri"])
            }
            if let reason = candidate["finishReason"] as? String {
                if reason == "MAX_TOKENS" { throw ProviderFailure.exceeded }
                guard reason == "STOP" else { throw ProviderFailure.refused }
                finished = true
            }
            let content = candidate["content"] as? JSONObject
            let parts = content?["parts"] as? [JSONObject] ?? []
            return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        case .deepSeek, .kimi, .custom:
            guard let choice = (object["choices"] as? [JSONObject])?.first else { return nil }
            if let reason = choice["finish_reason"] as? String {
                switch reason {
                case "stop": finished = true
                case "length": throw ProviderFailure.exceeded
                case "tool_calls", "function_call": throw ProviderFailure.unsupported
                default: throw ProviderFailure.refused
                }
            }
            return (choice["delta"] as? JSONObject)?["content"] as? String
        }
        return nil
    }
}

