import XCTest
@testable import ChatCore

final class MessageExcerptTests: XCTestCase {
    func testCaseInsensitiveMatchRetainsOriginalSpelling() throws {
        let hit = try XCTUnwrap(MessageExcerpt(finding: "  ответ\n", in: "Наш\nОТВЕТ здесь."))
        XCTAssertEqual(hit.before, "Наш ")
        XCTAssertEqual(hit.match, "ОТВЕТ")
        XCTAssertEqual(hit.after, " здесь.")
    }

    func testLongUnicodeMessageIsClippedAroundTheMatch() throws {
        let repeated = String(repeating: "👩🏽‍💻", count: 300)
        let hit = try XCTUnwrap(MessageExcerpt(finding: "swift", in: repeated + "Swift" + repeated))
        XCTAssertEqual(hit.before, "…" + String(repeating: "👩🏽‍💻", count: 32))
        XCTAssertEqual(hit.match, "Swift")
        XCTAssertEqual(hit.after, String(repeating: "👩🏽‍💻", count: 66) + "…")
    }

    func testEmptyQueriesAndAbsentWordsProduceNoResult() {
        XCTAssertNil(MessageExcerpt(finding: " \n", in: "Чат"))
        XCTAssertNil(MessageExcerpt(finding: "chat", in: "Чат"))
        XCTAssertNil(MessageExcerpt(finding: "chat", in: ""))
    }
}
