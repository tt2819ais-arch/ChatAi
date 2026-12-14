import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ChatCore

final class ProviderModesTests: XCTestCase, @unchecked Sendable {
    private typealias JSON = [String: Any]

    private func payload(_ config: ProviderConfig, think: Bool = false, web: Bool = false,
                         instructions: String? = nil) throws -> JSON {
        let request = try ProviderClient.makeRequest(config: config, apiKey: "fixture-only",
            messages: [ChatTurn(role: "user", content: "Question")], reasoning: think,
            webSearch: web, systemInstructions: instructions)
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? JSON)
    }

    private func decode(_ kind: ProviderKind, _ events: [String]) throws -> ProviderStreamDecoder {
        var parser = ProviderStreamDecoder(kind: kind)
        for event in events {
            for byte in ("data: " + event + "\r\n\r\n").utf8 { _ = try parser.feed(byte) }
        }
        return parser
    }

    func testCustomOptInIsBoundToThisModelAndEndpoint() throws {
        var config = ProviderConfig(kind: .custom, baseURL: "one.example/api", model: "gpt-5-mini")
        XCTAssertFalse(config.supportsReasoning)
        XCTAssertFalse(config.supportsWebSearch)
        XCTAssertThrowsError(try payload(config, think: true))
        XCTAssertThrowsError(try payload(config, web: true))
        let baseline = try payload(config)
        XCTAssertEqual(Set(baseline.keys), Set(["model", "stream", "messages"]))
        config.customReasoningEnabled = true
        let approved = try payload(config, think: true)
        XCTAssertEqual(approved["reasoning_effort"] as? String, "high")
        XCTAssertNil(approved["thinking"])
        XCTAssertNil(approved["tools"])
        XCTAssertNil(try payload(config)["reasoning_effort"])
        config.baseURL = "https://one.example/api/chat/completions"
        XCTAssertTrue(config.supportsReasoning)
        config.model = "another"
        XCTAssertFalse(config.supportsReasoning)
        config.model = "gpt-5-mini"
        config.baseURL = "two.example/api"
        XCTAssertFalse(config.supportsReasoning)
        XCTAssertThrowsError(try payload(config, think: true))
    }

    func testOldProviderProfilesRemainDecodableAndPricesAreOptional() throws {
        let legacy = Data(#"{"id":"a682c278-50f9-405f-afdf-25d5ae9505a5","name":"Old","baseURL":"https://api.example/v1","model":"example","kind":"custom"}"#.utf8)
        var config = try JSONDecoder().decode(ProviderConfig.self, from: legacy)
        XCTAssertNil(config.inputPricePerMillion)
        XCTAssertNil(config.outputPricePerMillion)
        XCTAssertFalse(config.customReasoningEnabled)
        config.customReasoningEnabled = true
        config.inputPricePerMillion = 0.8
        config.outputPricePerMillion = 4.0
        let data = try JSONEncoder().encode(config)
        let result = try JSONDecoder().decode(ProviderConfig.self, from: data)
        XCTAssertEqual(result, config)
        XCTAssertNil(try payload(config)["inputPricePerMillion"])
        XCTAssertNil(try payload(config)["outputPricePerMillion"])
    }

    func testUnknownModelsNeverReceiveProviderSpecificThinkingFields() throws {
        for kind in [ProviderKind.kimi, .deepSeek, .anthropic, .gemini, .openAI] {
            let config = ProviderConfig(kind: kind, model: "unknown-or-embedding-identifier")
            XCTAssertFalse(config.supportsWebSearch)
            XCTAssertFalse(config.supportsReasoning)
            XCTAssertThrowsError(try payload(config, web: true))
            XCTAssertThrowsError(try payload(config, think: true))
            let data = try payload(config)
            for key in ["reasoning", "reasoning_effort", "thinking", "output_config", "tools", "stream_options"] {
                XCTAssertNil(data[key])
            }
        }
    }

    func testNativeProtocolsAndInstructions() throws {
        let instruction = "Пиши коротко"
        let openAI = try payload(ProviderConfig(kind: .openAI), think: true, web: true, instructions: instruction)
        XCTAssertTrue((openAI["instructions"] as? String)?.contains(instruction) == true)
        XCTAssertEqual(openAI["tool_choice"] as? String, "required")
        XCTAssertEqual(openAI["max_tool_calls"] as? Int, 3)
        let claude = try payload(ProviderConfig(kind: .anthropic), think: true, web: true, instructions: instruction)
        XCTAssertEqual((claude["thinking"] as? JSON)?["type"] as? String, "adaptive")
        XCTAssertEqual((claude["tools"] as? [JSON])?.first?["type"] as? String, "web_search_20250305")
        XCTAssertTrue((claude["system"] as? String)?.contains(instruction) == true)
        let gemini = try payload(ProviderConfig(kind: .gemini), think: true, web: true, instructions: instruction)
        XCTAssertNotNil((gemini["tools"] as? [JSON])?.first?["googleSearch"])
        let generation = gemini["generationConfig"] as? JSON
        XCTAssertEqual((generation?["thinkingConfig"] as? JSON)?["thinkingLevel"] as? String, "HIGH")
        let system = gemini["systemInstruction"] as? JSON
        let geminiText = (system?["parts"] as? [JSON])?.first?["text"] as? String
        XCTAssertTrue(geminiText?.contains(instruction) == true)
        let deep = try payload(ProviderConfig(kind: .deepSeek), think: true, instructions: instruction)
        XCTAssertEqual((deep["thinking"] as? JSON)?["type"] as? String, "enabled")
        XCTAssertEqual(deep["reasoning_effort"] as? String, "high")
        XCTAssertEqual((deep["messages"] as? [JSON])?.first?["role"] as? String, "system")
        let kimi = try payload(ProviderConfig(kind: .kimi), think: true)
        XCTAssertNil(kimi["thinking"])
        XCTAssertEqual(kimi["reasoning_effort"] as? String, "high")
        XCTAssertEqual((kimi["stream_options"] as? JSON)?["include_usage"] as? Bool, true)
        XCTAssertThrowsError(try payload(ProviderConfig(kind: .kimi), instructions: String(repeating: "x", count: 32_769)))
    }

    func testOpenAICitationAndReportedUsage() throws {
        let decoder = try decode(.openAI, [
            #"{"type":"response.output_text.delta","delta":"Yes."}"#,
            #"{"type":"response.output_text.annotation.added","annotation":{"type":"url_citation","title":"Example","url":"https://example.org/story"}}"#,
            #"{"type":"response.completed","response":{"usage":{"input_tokens":42,"output_tokens":7},"output":[{"content":[{"annotations":[{"type":"url_citation","url":"https://example.org/story"}]}]}]}}"#
        ])
        XCTAssertNoThrow(try decoder.end(requireSources: true))
        XCTAssertEqual(decoder.sources.count, 1)
        XCTAssertEqual(decoder.sources.first?.title, "Example")
        XCTAssertEqual(decoder.usage.event, .usage(input: 42, output: 7))
    }

    func testClaudeUsageCumulativeAndCitation() throws {
        let decoder = try decode(.anthropic, [
            #"{"type":"message_start","message":{"usage":{"input_tokens":7,"cache_read_input_tokens":3,"output_tokens":1}}}"#,
            #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Result"}}"#,
            #"{"type":"content_block_delta","delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://example.org/s","title":"Source"}}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":15}}"#,
            #"{"type":"message_stop"}"#
        ])
        XCTAssertNoThrow(try decoder.end(requireSources: true))
        XCTAssertEqual(decoder.usage.event, .usage(input: 10, output: 15))
        XCTAssertEqual(decoder.sources.first?.title, "Source")
    }

    func testGeminiGroundingAndMetering() throws {
        let decoder = try decode(.gemini, [
            #"{"usageMetadata":{"promptTokenCount":30,"candidatesTokenCount":8,"thoughtsTokenCount":2},"candidates":[{"content":{"parts":[{"text":"Result"}]},"finishReason":"STOP","groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://example.org/source","title":"Source"}}]}}]}"#
        ])
        XCTAssertNoThrow(try decoder.end(requireSources: true))
        XCTAssertEqual(decoder.sources.first?.url.absoluteString, "https://example.org/source")
        XCTAssertEqual(decoder.usage.event, .usage(input: 30, output: 10))
    }

    func testChatCompletionsPostStopUsageAndMissingCounts() throws {
        let decoder = try decode(.kimi, [
            #"{"choices":[{"delta":{"content":"Result"},"finish_reason":null}]}"#,
            #"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
            #"{"choices":[],"usage":{"prompt_tokens":123,"completion_tokens":45}}"#,
            "[DONE]"
        ])
        XCTAssertEqual(decoder.usage.event, .usage(input: 123, output: 45))
        XCTAssertNoThrow(try decoder.end())
        let noUsage = try decode(.custom, [
            #"{"choices":[{"delta":{"content":"Response"},"finish_reason":"stop"}]}"#
        ])
        XCTAssertNoThrow(try noUsage.end())
        XCTAssertNil(noUsage.usage.event)
    }

    func testUnverifiedTextAndUnsafeLinksAreNotNativeSearchSources() throws {
        let decoder = try decode(.openAI, [
            #"{"type":"response.output_text.delta","delta":"I suggest https://example.org/somewhere"}"#,
            #"{"type":"response.output_text.annotation.added","annotation":{"type":"url_citation","url":"javascript:doSomething()"}}"#,
            #"{"type":"response.completed"}"#
        ])
        XCTAssertTrue(decoder.sources.isEmpty)
        XCTAssertThrowsError(try decoder.end(requireSources: true)) {
            XCTAssertEqual($0 as? ProviderFailure, .noSources)
        }
        XCTAssertThrowsError(try payload(ProviderClient.searchKeyProfile))
        XCTAssertThrowsError(try ProviderClient.modelsRequest(config: ProviderClient.searchKeyProfile, apiKey: "fixture"))
    }

    func testFallbackOnlySendsApprovedPhraseAndNeverOpensResults() async throws {
        let service = ChatTools { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(url.host, "api.search.brave.com")
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            XCTAssertEqual(parts?.queryItems?.first(where: { $0.name == "q" })?.value, "Only this phrase")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Subscription-Token"), "fixture")
            let body = Data(#"{"web":{"results":[{"url":"https://example.org/page","title":"Source","description":"Text only"},{"url":"https://example.org/page","title":"Duplicate"}]}}"#.utf8)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (body, response)
        }
        let result = try await ProviderClient.grounded(query: "Only this phrase", apiKey: "fixture", tools: service)
        XCTAssertEqual(result.sources.count, 1)
        XCTAssertEqual(result.context.role, "user")
        XCTAssertTrue(result.context.content.contains("Text only"))
        XCTAssertFalse(result.context.content.contains("fixture"))
    }

    func testNoFallbackResultsAreReportedHonestly() async throws {
        let service = ChatTools { request in
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"web":{"results":[]}}"#.utf8), response)
        }
        do {
            _ = try await ProviderClient.grounded(query: "Unlisted", apiKey: "fixture", tools: service)
            XCTFail("An empty search must not be called verified")
        } catch let failure as ProviderFailure { XCTAssertEqual(failure, .noSources) }
    }
}

