import SwiftUI
import ChatCore

/// Searches the active conversation locally. Navigation belongs to the parent:
/// record the selection, dismiss, and scroll only once the sheet is out of the way.
struct ChatSearchSheet: View {
    let messages: [ChatLine]
    let onPick: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var results: [Hit] = []
    @State private var completed: String?

    private struct Hit: Identifiable, Sendable {
        let id: UUID
        let user: Bool
        let excerpt: MessageExcerpt

        init?(_ message: ChatLine, term: String) {
            guard message.role == "assistant" || message.role == "user",
                  let excerpt = MessageExcerpt(finding: term, in: message.text) else { return nil }
            id = message.id
            user = message.role == "user"
            self.excerpt = excerpt
        }

        var highlighted: AttributedString {
            var emphasis = AttributedString(excerpt.match)
            emphasis.inlinePresentationIntent = .stronglyEmphasized
            emphasis.foregroundColor = Orbit.accent
            return AttributedString(excerpt.before) + emphasis + AttributedString(excerpt.after)
        }
    }

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Orbit.secondary).accessibilityHidden(true)
                    TextField("Слово или фраза", text: $query)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit { focused = false }
                        .accessibilityIdentifier("chat.search.query")
                    if !query.isEmpty {
                        Button { query = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Orbit.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Очистить поиск")
                    }
                }
                .padding(.leading, 14).padding(.trailing, query.isEmpty ? 12 : 0)
                .frame(minHeight: 46)
                .background(Orbit.inset, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .padding(.horizontal, 16).padding(.vertical, 10)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if messages.isEmpty {
                            hint("В этом чате пока нет сообщений.")
                        } else if term.isEmpty {
                            hint("Поиск по твоим сообщениям и ответам в этом чате.")
                        } else if completed != term {
                            ProgressView("Поиск…").frame(maxWidth: .infinity).padding(.top, 26)
                        } else if results.isEmpty {
                            hint("Ничего не найдено. Попробуй другое слово.")
                        } else {
                            hint("Найдено сообщений: \(results.count)")
                            ForEach(results) { hit in
                                Button {
                                    focused = false
                                    onPick(hit.id)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(hit.user ? "Ты" : "Ассистент")
                                            Spacer()
                                            Image(systemName: "arrow.up.right").accessibilityHidden(true)
                                        }
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Orbit.secondary)
                                        Text(hit.highlighted).font(.body).multilineTextAlignment(.leading)
                                    }
                                    .padding(.vertical, 14)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Перейти к сообщению")
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Orbit.canvas.ignoresSafeArea())
            .foregroundStyle(Orbit.ink)
            .navigationTitle("Поиск в чате")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear { focused = !messages.isEmpty }
            .task(id: term) { await search(term) }
            .onChange(of: messages.last?.text) { _, _ in
                // Streaming only changes the last message; don't rescan the history.
                guard completed == term, !term.isEmpty, let last = messages.last else { return }
                if results.first?.id == last.id { results.removeFirst() }
                if let hit = Hit(last, term: term) { results.insert(hit, at: 0) }
            }
        }
    }

    private func hint(_ value: String) -> some View {
        Text(value).font(.subheadline).foregroundStyle(Orbit.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
    }

    private func search(_ term: String) async {
        completed = nil
        guard !term.isEmpty else { results = []; return }
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        let snapshot = messages
        let hits = await withTaskGroup(of: [Hit].self) { group -> [Hit] in
            group.addTask {
                var output: [Hit] = []
                for message in snapshot.reversed() {
                    if Task.isCancelled { return [] }
                    if let hit = Hit(message, term: term) { output.append(hit) }
                }
                return output
            }
            return await group.next() ?? []
        }
        guard !Task.isCancelled else { return }
        results = hits
        completed = term
    }
}
