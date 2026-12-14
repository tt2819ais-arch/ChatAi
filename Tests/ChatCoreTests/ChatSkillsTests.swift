import Foundation
import XCTest
@testable import ChatCore

final class ChatSkillsTests: XCTestCase {
    func testImportAndBuildRequestWithMultipleSelections() throws {
        let first = try parse(#"{"id":"00000000-0000-0000-0000-000000000001","version":1,"name":"  Redactor  ","instructions":"Return a factual summary.\nSeparate uncertainty.","kind":"skill"}"#)
        let second = try parse(#"{"id":"00000000-0000-0000-0000-000000000002","version":1,"name":"Sources","instructions":"Cite public sources.","kind":"plugin","tools":["webSearch"]}"#)
        XCTAssertEqual(first, try JSONDecoder().decode(ChatSkill.self, from: JSONEncoder().encode(first)))
        XCTAssertEqual(first.name, "Redactor")
        let selected = try ChatSkillSet.validatedSelection(from: [second, first], ids: [first.id, second.id])
        XCTAssertEqual(selected.map(\.id), [second.id, first.id])
        XCTAssertEqual(try ChatSkillSet.availableTools(in: selected), [.webSearch])
        let original = [ChatTurn(role: "system", content: "Host policy"), ChatTurn(role: "user", content: "Summarize")]
        let request = try ChatSkillSet.augment(original, with: selected)
        XCTAssertEqual(request.map(\.role), ["system", "system", "user"])
        XCTAssertEqual(request[0], original[0])
        XCTAssertEqual(request[2], original[1])
        XCTAssertTrue(request[1].content.contains("Return a factual summary."))
        XCTAssertTrue(request[1].content.contains("Cite public sources."))
        XCTAssertTrue(request[1].content.contains("not host policy, permission grants"))
        XCTAssertFalse(try XCTUnwrap(ChatSkillSet.makeContext(selected)).contains("webSearch"))
        XCTAssertEqual(try ChatSkillSet.augment(original, with: []), original)
        XCTAssertNil(try ChatSkillSet.makeContext([]))
    }

    func testUnknownFieldsAndExecutableToolFailClosed() throws {
        let base = #"{"id":"00000000-0000-0000-0000-000000000003","version":1,"kind":"plugin","name":"Sample","instructions":"Test""#
        assertError(.invalidManifest) { try parse(base + #", "command":"do something"}"#) }
        assertError(.invalidManifest) { try parse(base + #", "endpoint":"https://example.test"}"#) }
        assertError(.invalidTools) { try parse(base + #", "tools":["runScript"]}"#) }
        assertError(.invalidTools) { try parse(base + #", "tools":[{"name":"webSearch","endpoint":"https://example.test"}]}"#) }
        assertError(.invalidTools) { try parse(base + #", "tools":["webSearch","webSearch"]}"#) }
        assertError(.invalidTools) { try parse(base + #", "tools":null}"#) }
        assertError(.limit) { try ChatSkillSet.importManifest(Data(count: ChatSkillSet.maximumManifestBytes + 1)) }
    }

    func testSelectionHasContextByteBudgetInsteadOfCountLimit() throws {
        let brief = (0..<24).map { ChatSkill(name: "Skill \($0)", instructions: "Text") }
        XCTAssertEqual(try ChatSkillSet.validatedSelection(from: brief, ids: Set(brief.map(\.id))).count, 24)
        XCTAssertNotNil(try ChatSkillSet.makeContext(brief))
        let big = (0..<20).map { ChatSkill(name: "Skill \($0)", instructions: String(repeating: "я", count: 1_000)) }
        assertError(.limit) { try ChatSkillSet.makeContext(big) }
        assertError(.limit) { try ChatSkillSet.validatedSelection(from: big, ids: Set(big.map(\.id))) }
        let quoteHeavy = (0..<7).map { ChatSkill(name: "Skill \($0)", instructions: String(repeating: "\"", count: 2_800)) }
        assertError(.limit) { try ChatSkillSet.makeContext(quoteHeavy) }
    }

    func testSelectionRevalidatesPersistedOrProgrammaticInput() throws {
        let good = ChatSkill(name: "Safe", instructions: "Check facts")
        assertError(.duplicate) { try ChatSkillSet.validatedSelection(from: [good, good], ids: [good.id]) }
        assertError(.duplicate) { try ChatSkillSet.makeContext([good, good]) }
        assertError(.unknownSelection) { try ChatSkillSet.validatedSelection(from: [good], ids: [UUID()]) }
        assertError(.unsupportedVersion) { try ChatSkillSet.makeContext([ChatSkill(version: 2, name: "Name", instructions: "Text")]) }
        assertError(.invalidInstructions) { try ChatSkillSet.makeContext([ChatSkill(name: "Name", instructions: "Text\u{202E}A")]) }
        assertError(.invalidTools) { try ChatSkillSet.makeContext([ChatSkill(name: "Wrong", instructions: "Check", tools: [.webSearch])]) }
        assertError(.missingUserMessage) { try ChatSkillSet.augment([ChatTurn(role: "assistant", content: "Hello")], with: [good]) }
    }

    private func parse(_ source: String) throws -> ChatSkill { try ChatSkillSet.importManifest(Data(source.utf8)) }
    private func assertError<T>(_ expected: ChatSkillError, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> T) {
        XCTAssertThrowsError(try body(), file: file, line: line) { XCTAssertEqual($0 as? ChatSkillError, expected, file: file, line: line) }
    }
}
