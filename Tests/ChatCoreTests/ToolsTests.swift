import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ChatCore

final class ToolsTests: XCTestCase, @unchecked Sendable {
    func testSearchEncodesQueryDoesNotSendKeyInURL() async throws {
        let service = ChatTools { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "api.search.brave.com")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value, "test & query")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Subscription-Token"), "fixture-key")
            XCTAssertFalse(url.absoluteString.contains("fixture-key"))
            let body = Data(#"{"web":{"results":[{"title":"Example","url":"https://example.com","description":"Plain"},{"title":"Rejected","url":"http://example.com"}]}}"#.utf8)
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let results = try await service.webSearch("test & query", apiKey: "fixture-key")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.snippet, "Plain")
    }

    func testCatalogIgnoresExecutableRemotes() async throws {
        let service = ChatTools { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "registry.modelcontextprotocol.io")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Subscription-Token"))
            let body = Data(#"{"servers":[{"server":{"name":"sample/server","version":"1","websiteUrl":"javascript:alert(1)","remotes":[{"url":"https://ignored.example"}]}}]}"#.utf8)
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let results = try await service.searchCatalog("sample")
        XCTAssertEqual(results.map(\.name), ["sample/server"])
        XCTAssertNil(results.first?.website)
    }

    func testOversize() async throws {
        let service = ChatTools { request in
            (Data(count: 512 * 1024 + 1), HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do { _ = try await service.searchCatalog("valid"); XCTFail("Expected limit") }
        catch let error as ChatToolsError { XCTAssertEqual(error, .responseTooLarge) }
    }
}

