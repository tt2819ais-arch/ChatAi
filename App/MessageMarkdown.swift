import SwiftUI
import UIKit
import ChatCore

/// Per-message formatting. Keep one parse in flight and only the newest pending
/// delta snapshot; an active stream never cancels every job before it can paint.
struct MessageMarkdown: View {
    let text: String
    let isStreaming: Bool

    @State private var blocks: [FormattedBlock] = []
    @State private var parsing: String?
    @State private var waiting: String?

    var body: some View {
        let request = parsing
        VStack(alignment: .leading, spacing: 12) {
            if blocks.isEmpty {
                Text(verbatim: text).lineSpacing(4).textSelection(.enabled)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .prose(let value):
                        Text(value).lineSpacing(4).textSelection(.enabled)
                    case .heading(let level, let value):
                        Text(value)
                            .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                            .accessibilityAddTraits(.isHeader)
                            .textSelection(.enabled)
                    case .code(let language, let source):
                        CodeSample(language: language, source: source)
                    }
                }
            }
        }
        .font(.body)
        .foregroundStyle(Orbit.ink)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme?.lowercased() == "https", url.host != nil,
                  url.user == nil, url.password == nil else { return .discarded }
            return .systemAction
        })
        .onChange(of: text, initial: true) { _, next in
            if parsing == nil { parsing = next }
            else { waiting = next }
        }
        .task(id: request) {
            guard let request else { return }
            let result = await withTaskGroup(of: [FormattedBlock].self) { group -> [FormattedBlock] in
                group.addTask { FormattedBlock.render(request) }
                return await group.next() ?? []
            }
            guard !Task.isCancelled else { return }
            blocks = result
            if isStreaming {
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            parsing = waiting == request ? nil : waiting
            waiting = nil
        }
    }
}

private enum FormattedBlock: Sendable {
    case prose(AttributedString)
    case heading(Int, AttributedString)
    case code(String?, String)

    static func render(_ text: String) -> [Self] {
        var output: [Self] = []
        for block in MarkdownBlock.parse(text) {
            if Task.isCancelled { return [] }
            switch block {
            case .prose(let value):
                output.append(.prose(inline(value)))
            case .heading(let level, let title):
                output.append(.heading(level, inline(title)))
            case .code(let language, let source):
                output.append(.code(language, source))
            }
        }
        return output
    }

    /// SwiftUI's Text renders the native strong/emphasis/code presentation intents
    /// with the user's Dynamic Type size, without splitting a paragraph into views.
    private static func inline(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
    }
}

private struct CodeSample: View {
    let language: String?
    let source: String
    @State private var copied: String?

    var body: some View {
        let confirmed = copied == source
        let label = confirmed ? "Скопировано" : "Копировать"
        let symbol = confirmed ? "checkmark" : "doc.on.doc"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: language ?? "Код")
                    .font(.system(.footnote, design: .monospaced).weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Orbit.secondary)
                Spacer(minLength: 0)
                Button {
                    UIPasteboard.general.string = source
                    copied = source
                    UIAccessibility.post(notification: .announcement, argument: "Код скопирован")
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(label, systemImage: symbol).fixedSize()
                        Image(systemName: symbol)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Orbit.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(source.isEmpty)
                .accessibilityLabel(confirmed ? "Код скопирован" : "Копировать код")
                .accessibilityIdentifier("message.copyCode")
            }
            .padding(.horizontal, 12)
            .background(Orbit.inset)
            ScrollView(.horizontal) {
                Text(verbatim: source)
                    .font(.system(.subheadline, design: .monospaced))
                    .lineSpacing(3)
                    .fixedSize(horizontal: true, vertical: true)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("message.code")
        }
        .background(Orbit.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Orbit.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            copied = nil
        }
    }
}
