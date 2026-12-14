import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ChatCore

final class ProvidersTests: XCTestCase {
    private func request(_ kind: ProviderKind, reasoning: Bool = false, web: Bool = false,
                         images: [ChatImage] = []) throws -> URLRequest {
        var config = ProviderConfig(kind: kind)
        if kind == .custom {
            config.baseURL = "https://provider.example/v1/"
            config.model = "my-model"
        }
        return try ProviderClient.makeRequest(config: config, apiKey: "fixture-only", messages: [
            ChatTurn(role: "system", content: "Be brief"),
            ChatTurn(role: "user", content: "Привет! 👋", images: images)
        ], reasoning: reasoning, webSearch: web)
    }

    private func payload(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    private func decode(_ text: String, kind: ProviderKind) throws -> String {
        var decoder = ProviderStreamDecoder(kind: kind)
        var answer = ""
        for byte in text.utf8 {
            if let text = try decoder.feed(byte) { answer += text }
        }
        return try answer + decoder.end()
    }

    func testProviderProtocolRouting() throws {
        let openAI = try request(.openAI, reasoning: true, web: true)
        XCTAssertEqual(openAI.httpMethod, "POST")
        XCTAssertEqual(openAI.url?.path, "/v1/responses")
        let body = try payload(openAI)
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertNotNil(body["input"])
        XCTAssertEqual((body["tools"] as? [[String: String]])?.first?["type"], "web_search")
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "high")
        let anthropic = try request(.anthropic, reasoning: true)
        XCTAssertNotNil(anthropic.value(forHTTPHeaderField: "x-api-key"))
        XCTAssertNil(anthropic.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(try payload(anthropic)["system"] as? String, "Be brief")
        let gemini = try request(.gemini, reasoning: true, web: true)
        XCTAssertEqual(gemini.url?.query, "alt=sse")
        XCTAssertTrue(gemini.url?.path.hasSuffix(":streamGenerateContent") == true)
        XCTAssertFalse(gemini.url?.absoluteString.contains("fixture-only") == true)
        XCTAssertNotNil(gemini.value(forHTTPHeaderField: "x-goog-api-key"))
        XCTAssertNotNil(try payload(gemini)["systemInstruction"])
        XCTAssertNil(try payload(gemini)["messages"])
        for kind in [ProviderKind.deepSeek, .kimi, .custom] {
            let req = try request(kind)
            XCTAssertEqual(req.url?.path, "/v1/chat/completions")
            XCTAssertNotNil(req.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNotNil(try payload(req)["messages"])
        }
        XCTAssertEqual(try payload(request(.kimi, reasoning: true))["reasoning_effort"] as? String, "high")
        XCTAssertThrowsError(try request(.custom, web: true))
        XCTAssertThrowsError(try request(.custom, reasoning: true))
    }

    func testEndpointRestrictionAndKeyBinding() throws {
        var preset = ProviderConfig(kind: .openAI)
        preset.baseURL = "https://another.example/api"
        XCTAssertThrowsError(try preset.checkedURL())
        var custom = ProviderConfig(kind: .custom, baseURL: "https://a.example/v1", model: "test")
        let prior = try custom.keyAccount
        custom.baseURL = "https://b.example/v1"
        XCTAssertNotEqual(prior, try custom.keyAccount)
        for value in ["http://example.org", "https://a:b@example.org", "https://host?token=1",
                      "https://a.example/#fragment", "https://", "https://a.example/../other"] {
            custom.baseURL = value
            XCTAssertThrowsError(try custom.checkedURL(), value)
        }
        XCTAssertThrowsError(try ProviderClient.checkedKey("one\r\ntwo"))
        XCTAssertThrowsError(try ProviderClient.checkedKey(" "))
        XCTAssertThrowsError(try ProviderClient.validate(config: ProviderConfig(kind: .gemini, model: "unsafe/name")))
    }

    func testPastedCustomEndpointsNormalizeToStableRoutes() throws {
        let samples: [(String, String)] = [
            ("  \nHTTPS://API.Example.COM/\t", "https://api.example.com/v1"),
            ("api.example.com", "https://api.example.com/v1"),
            ("api.example.com:8443/api/v1/", "https://api.example.com:8443/api/v1"),
            ("https://api.example.com/v1", "https://api.example.com/v1"),
            ("https://api.example.com/v1/chat/completions/", "https://api.example.com/v1"),
            ("https://api.example.com/models", "https://api.example.com/v1"),
            ("https://api.example.com/Org/openai/v1/models/", "https://api.example.com/Org/openai/v1"),
            ("api.example.com/Org/api/v1/chat/completions", "https://api.example.com/Org/api/v1"),
            ("api.example.com/gateway", "https://api.example.com/gateway"),
            ("api.example.com/models-v2", "https://api.example.com/models-v2")
        ]
        for (raw, expected) in samples {
            var config = ProviderConfig(kind: .custom, baseURL: raw)
            XCTAssertEqual(try ProviderClient.normalizedBaseURL(for: config), expected, raw)
            let lookup = try ProviderClient.modelsRequest(config: config, apiKey: "fixture-only")
            XCTAssertEqual(lookup.url?.absoluteString, expected + "/models", raw)
            XCTAssertEqual(lookup.httpMethod, "GET")
            XCTAssertNil(lookup.httpBody)
            XCTAssertThrowsError(try ProviderClient.validate(config: config)) {
                XCTAssertEqual($0 as? ProviderFailure, .invalidModel)
            }
            config.model = "organization/real-model-id"
            let request = try ProviderClient.makeRequest(config: config, apiKey: "fixture-only",
                messages: [ChatTurn(role: "user", content: "Test")], reasoning: false, webSearch: false)
            XCTAssertEqual(request.url?.absoluteString, expected + "/chat/completions", raw)
            config.baseURL = expected
            XCTAssertEqual(try ProviderClient.normalizedBaseURL(for: config), expected)
        }
    }

    func testCustomURLValidationRejectsInvalidAddressesBeforeSending() throws {
        let bad = [
            "", "  ", "not a url", "api", "file:///tmp", "http://api.example.org/v1",
            "https://localhost:8080/v1", "https://127.0.0.1:1234", "https://[::1]",
            "https://api.example.org:0", "https://api.example.org:66000/v1",
            "https://api.example.org:abc/v1", "https://api.example.org:/v1",
            "https://user:pass@api.example.org", "https://api.example.org/v1?key=wrong",
            "https://api.example.org/v1#x", "api.example.org/%2e%2e/other", "api.example.org/a%2fb",
            "https://bad..example.org", "api.example.org/a//b", "api.example.org\\bad"
        ]
        for value in bad {
            let config = ProviderConfig(kind: .custom, baseURL: value, model: "test")
            XCTAssertThrowsError(try ProviderClient.normalizedBaseURL(for: config), value)
            XCTAssertThrowsError(try ProviderClient.modelsRequest(config: config, apiKey: "fixture-only"), value)
        }
        for kind in ProviderKind.allCases where kind != .custom {
            let config = ProviderConfig(kind: kind, baseURL: "https://api.example.org/v1")
            XCTAssertThrowsError(try ProviderClient.normalizedBaseURL(for: config))
        }
    }

    func testLegacyKeyLookupCannotCrossOriginsOrTenantPrefixes() throws {
        var config = ProviderConfig(kind: .custom, baseURL: "https://api.example.org/v1/chat/completions")
        let original = try config.keyAccount
        XCTAssertEqual(original, "custom|https://api.example.org/v1")
        XCTAssertTrue(try config.keyAccounts.contains("custom|https://api.example.org/v1/chat/completions"))
        config.baseURL = "api.example.org/v1/"
        XCTAssertEqual(original, try config.keyAccount)
        XCTAssertTrue(try config.keyAccounts.contains("custom|https://api.example.org"))
        for other in ["new.example.org/v1", "api.example.org:8443/v1", "api.example.org/Other/v1"] {
            config.baseURL = other
            XCTAssertFalse(try config.keyAccounts.contains(original))
        }
    }

    func testImageRoutingAndLimits() throws {
        let image = ChatImage(data: Data([1, 2, 3]), mimeType: "image/png")
        for kind in [ProviderKind.openAI, .gemini, .anthropic, .kimi] {
            let data = try XCTUnwrap(try request(kind, images: [image]).httpBody)
            XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("AQID"))
        }
        XCTAssertThrowsError(try request(.deepSeek, images: [image]))
        XCTAssertThrowsError(try request(.openAI, images: Array(repeating: image, count: 6)))
        XCTAssertThrowsError(try request(.gemini, images: [ChatImage(data: Data(), mimeType: "image/png")]))
    }

    func testCatalogFormats() throws {
        let a = Data(#"{"data":[{"id":"z"},{"id":"b"},{"id":"z"}]}"#.utf8)
        XCTAssertEqual(try ProviderClient.parseModels(a), ["b", "z"])
        let g = Data(#"{"models":[{"name":"models/gem","supportedGenerationMethods":["generateContent"]},{"name":"models/embed","supportedGenerationMethods":["embedContent"]}]}"#.utf8)
        XCTAssertEqual(try ProviderClient.parseModels(g), ["gem"])
        XCTAssertThrowsError(try ProviderClient.parseModels(Data(#"{"data":[]}"#.utf8)))
    }

    func testOpenAIUnicodeCRLFAndReferences() throws {
        let text = ": keepalive\r\nevent: response.output_text.delta\r\n"
            + "data: {\"type\":\"response.output_text.delta\",\r\ndata: \"delta\":\"Кот 🐱\"}\r\n\r\n"
            + #"data: {"type":"response.output_text.annotation.added","annotation":{"type":"url_citation","url":"https://example.org/a"}}"# + "\n\n"
            + #"data: {"type":"response.completed"}"# + "\n\n"
        XCTAssertEqual(try decode(text, kind: .openAI), "Кот 🐱\n\nИсточники:\n1. https://example.org/a")
    }

    func testHiddenDeltasNeverReachUser() throws {
        let claude = #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"secret"}}"# + "\n\n"
            + #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Показать"}}"# + "\n\n"
            + #"data: {"type":"message_stop"}"# + "\n\n"
        XCTAssertEqual(try decode(claude, kind: .anthropic), "Показать")
        let gemini = #"data: {"candidates":[{"content":{"parts":[{"text":"secret","thought":true},{"text":"Visible"}]},"finishReason":"STOP"}]}"# + "\n\n"
        XCTAssertEqual(try decode(gemini, kind: .gemini), "Visible")
        let compatible = #"data: {"choices":[{"delta":{"reasoning_content":"secret","content":"ok"}}]}"# + "\n\ndata: [DONE]\n\n"
        for kind in [ProviderKind.deepSeek, .kimi, .custom] {
            XCTAssertEqual(try decode(compatible, kind: kind), "ok")
        }
    }

    func testEOFAndInvalidStreamsAreNotSuccess() throws {
        let partial = #"data: {"choices":[{"delta":{"content":"partial"}}]}"# + "\n\n"
        XCTAssertThrowsError(try decode(partial, kind: .custom)) {
            XCTAssertEqual($0 as? ProviderFailure, .interrupted)
        }
        XCTAssertThrowsError(try decode("data: invalid\n\n", kind: .gemini))
        XCTAssertThrowsError(try decode("data: [DONE]\n\n", kind: .anthropic))
        XCTAssertThrowsError(try decode("data: [DONE]\n\n", kind: .kimi))
        XCTAssertThrowsError(try decode(#"data: {"type":"response.failed"}"# + "\n\n", kind: .openAI))
        XCTAssertThrowsError(try decode(#"data: {"choices":[{"finish_reason":"tool_calls"}]}"# + "\n\n", kind: .custom))
        XCTAssertThrowsError(try decode(#"data: {"choices":[{"finish_reason":"length"}]}"# + "\n\n", kind: .deepSeek))
    }

    func testHTTPFailureStatusAndRetryAfter() throws {
        for status in [301, 400, 401, 403, 404, 429, 500, 503] {
            let url = try XCTUnwrap(URL(string: "https://example.org"))
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status,
                                                       httpVersion: nil, headerFields: ["Retry-After": "12"]))
            XCTAssertThrowsError(try ProviderClient.check(response)) {
                XCTAssertEqual($0 as? ProviderFailure, .http(status, retrySeconds: 12))
            }
        }
    }
}

