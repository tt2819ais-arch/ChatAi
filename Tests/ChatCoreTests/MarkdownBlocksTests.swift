import XCTest
@testable import ChatCore

final class MarkdownBlocksTests: XCTestCase {
    func testInlineMarkdownStaysInProseAndCodeIsLiteral() {
        let sample = "**План** и `let`\n\n```swift title=demo\n  let s = \"**literal**\"\n\n```\n\nГотово!"
        XCTAssertEqual(MarkdownBlock.parse(sample), [
            .prose("**План** и `let`"),
            .code(language: "swift", source: "  let s = \"**literal**\"\n"),
            .prose("Готово!")
        ])
    }

    func testUnfinishedStreamAndClosingFence() {
        let partial = "До\n```python\nprint('привет')"
        let expected: [MarkdownBlock] = [.prose("До"), .code(language: "python", source: "print('привет')")]
        XCTAssertEqual(MarkdownBlock.parse(partial), expected)
        XCTAssertEqual(MarkdownBlock.parse(partial + "\n```"), expected)
        XCTAssertEqual(MarkdownBlock.parse(partial + "\n```\nПосле"), expected + [.prose("После")])
    }

    func testLongerFenceAllowsNestedShortFences() {
        let sample = "````markdown\n```swift\n# not a heading\n```\n`````"
        XCTAssertEqual(MarkdownBlock.parse(sample), [
            .code(language: "markdown", source: "```swift\n# not a heading\n```")
        ])
    }

    func testMultipleBlocksCRLFAndTildes() {
        let sample = "## Пример\r\n  ~~~c++\r\n\tint a;\r\n  a++;  \r\n~~~ \r\n```\r\n```"
        XCTAssertEqual(MarkdownBlock.parse(sample), [
            .heading(level: 2, text: "Пример"),
            .code(language: "c++", source: "\tint a;\r\n  a++;  "),
            .code(language: nil, source: "")
        ])
    }

    func testNotAllMarkersAreBlockDelimiters() {
        let sample = "#tag\n```inline```\n    ```swift\nfoo ``` bar\n####### not a header"
        XCTAssertEqual(MarkdownBlock.parse(sample), [.prose(sample)])
        XCTAssertTrue(MarkdownBlock.parse("").isEmpty)
    }

    func testDifferentFenceAndTrailingTextDoNotCloseCode() {
        let sample = "~~~txt\n```\n~~~ suffix\n  ~~~~"
        XCTAssertEqual(MarkdownBlock.parse(sample), [.code(language: "txt", source: "```\n~~~ suffix")])
    }
}
