import Foundation

/// Block boundaries are separate from inline Markdown. In particular, never
/// interpret asterisks, links or headings inside a literal code sample.
public enum MarkdownBlock: Equatable, Sendable {
    case prose(String)
    case heading(level: Int, text: String)
    case code(language: String?, source: String)

    /// A missing closing fence is normal while a response is streaming.
    /// Keep code verbatim, excluding only the line break that introduces a closing fence.
    public static func parse(_ text: String) -> [Self] {
        var blocks: [Self] = []
        var fence: (marker: Character, width: Int, language: String?)?
        var start = text.startIndex
        var cursor = start

        func appendProse(until end: String.Index) {
            let value = text[start..<end].trimmingCharacters(in: .newlines)
            if !value.isEmpty { blocks.append(.prose(value)) }
        }

        while cursor < text.endIndex {
            let lineStart = cursor
            let end = text[cursor...].firstIndex(where: \.isNewline) ?? text.endIndex
            cursor = end == text.endIndex ? end : text.index(after: end)
            let line = text[lineStart..<end]
            let indentation = line.prefix(4).prefix(while: { $0 == " " }).count
            guard indentation < 4 else { continue }
            let trimmed = line.dropFirst(indentation)
            guard let first = trimmed.first, first == "`" || first == "~" || first == "#" else { continue }
            let run = trimmed.prefix(while: { $0 == first }).count
            let remainder = trimmed.dropFirst(run)

            if let open = fence {
                guard first == open.marker, run >= open.width,
                      remainder.allSatisfy(\.isWhitespace) else { continue }
                var body = text[start..<lineStart]
                if body.last?.isNewline == true { body = body.dropLast() }
                blocks.append(.code(language: open.language, source: String(body)))
                start = cursor
                fence = nil
            } else if first == "#" {
                guard run <= 6, remainder.first?.isWhitespace == true else { continue }
                let title = remainder.trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { continue }
                appendProse(until: lineStart)
                blocks.append(.heading(level: run, text: title))
                start = cursor
            } else {
                guard run >= 3, first != "`" || !remainder.contains("`") else { continue }
                let info = remainder.drop(while: \.isWhitespace).prefix(while: { !$0.isWhitespace })
                appendProse(until: lineStart)
                fence = (first, run, info.isEmpty ? nil : String(info.prefix(48)))
                start = cursor
            }
        }
        if let open = fence {
            blocks.append(.code(language: open.language, source: String(text[start...])))
        } else {
            appendProse(until: text.endIndex)
        }
        return blocks
    }
}
