import Foundation

/// One result per message. Slice around the match, never the beginning of a
/// long answer. The displayed excerpt keeps the spelling the user actually saw.
public struct MessageExcerpt: Equatable, Sendable {
    public let before: String
    public let match: String
    public let after: String

    public init?(finding query: String, in message: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty,
              let range = message.range(of: term, options: [.caseInsensitive, .diacriticInsensitive],
                                        locale: .current) else { return nil }
        let left = message[..<range.lowerBound].suffix(32)
        let middle = message[range].prefix(72)
        let right = message[range.upperBound...].prefix(66)
        func compact(_ text: Substring) -> String {
            String(text.map { $0.isWhitespace ? Character(" ") : $0 })
        }
        before = (left.startIndex == message.startIndex ? "" : "…") + compact(left)
        match = compact(middle) + (middle.endIndex == range.upperBound ? "" : "…")
        after = compact(right) + (right.endIndex == message.endIndex ? "" : "…")
    }
}
