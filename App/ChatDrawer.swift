import SwiftUI

/// The parent owns interactive presentation, outside taps and the escape gesture.
@MainActor
struct ChatDrawer: View {
    let model: ChatState
    let onClose: () -> Void
    let onSettings: () -> Void

    @State private var query = ""
    @State private var matches: Set<UUID> = []
    @State private var completed: SearchKey?
    @State private var pending: Pending?
    @FocusState private var searching: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct SearchKey: Equatable {
        let term: String
        let count: Int
        let generating: Bool
    }

    private enum Pending {
        case delete(UUID, String)
        case switchChat(UUID?)

        var title: String {
            switch self {
            case .delete: return "Удалить чат?"
            case .switchChat: return "Сменить чат?"
            }
        }
    }

    var body: some View {
        let key = SearchKey(term: query.trimmingCharacters(in: .whitespacesAndNewlines),
                            count: model.chats.count, generating: model.running)
        VStack(alignment: .leading, spacing: 0) {
            if !searching { heading }
            searchField.padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if key.term.isEmpty {
                        newChat
                    }
                    if !key.term.isEmpty && key != completed {
                        ProgressView("Поиск…").frame(maxWidth: .infinity).padding(.top, 26)
                    } else {
                        history(for: key)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .task(id: key) { await search(key) }
            if !searching { settings }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Orbit.canvas.ignoresSafeArea())
        .foregroundStyle(Orbit.ink)
        .buttonStyle(.plain)
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { action in
            switch action {
            case .delete(let id, _):
                Button("Удалить", role: .destructive) { model.deleteChat(id) }
            case .switchChat(let id):
                Button("Продолжить") { navigate(to: id) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { action in
            switch action {
            case .delete(_, let title):
                Text("«\(title)» и все сообщения этого чата будут удалены с устройства. Это нельзя отменить.")
            case .switchChat:
                Text(model.running
                     ? "Ответ в текущем чате остановится. Неотправленные вложения будут сняты."
                     : "Неотправленные вложения нужно будет прикрепить заново. Текст черновика останется.")
            }
        }
    }

    private var heading: some View {
        HStack(spacing: 10) {
            OrbitEmblem(size: 29)
            Text("Чаты")
                .font(.system(.title2, design: .serif).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Закрыть историю")
            .accessibilityIdentifier("drawer.close")
        }
        .padding(.leading, 20).padding(.trailing, 9).padding(.top, 6)
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Orbit.secondary).accessibilityHidden(true)
                TextField("Поиск", text: $query)
                    .focused($searching)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { searching = false }
                    .accessibilityLabel("Поиск по чатам и сообщениям")
                    .accessibilityIdentifier("drawer.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Orbit.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Очистить поиск")
                }
            }
            .padding(.leading, 13)
            .padding(.trailing, query.isEmpty ? 12 : 0)
            .frame(minHeight: 46)
            .background(Orbit.inset, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            if searching {
                Button { searching = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Скрыть клавиатуру")
            }
        }
    }

    private var newChat: some View {
        Button { select(nil) } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil").accessibilityHidden(true)
                Text("Новый чат").multilineTextAlignment(.leading)
            }
            .font(.body.weight(.semibold)).foregroundStyle(Orbit.accent)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("drawer.new")
    }

    @ViewBuilder private func history(for key: SearchKey) -> some View {
        let all = key.term.isEmpty
        let rows = model.chats.filter { thread in
            let hasContent = !thread.lines.isEmpty || !thread.draft.isEmpty
            return hasContent && (all || matches.contains(thread.id))
        }
        if rows.isEmpty {
            Text(all ? "Здесь появятся твои чаты." : "Ничего не найдено. Попробуй другое слово.")
                .font(.subheadline).foregroundStyle(Orbit.secondary)
                .padding(.horizontal, 12).padding(.top, 18)
        } else {
            Text(all ? "Недавние" : "Результаты")
                .font(.footnote.weight(.semibold)).foregroundStyle(Orbit.secondary)
                .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { chat in
                chatRow(chat)
            }
        }
    }

    private func chatRow(_ chat: ChatThread) -> some View {
        let selected = model.active == chat.id
        let draft = !chat.draft.isEmpty
        let title = chat.lines.isEmpty && draft ? String(chat.draft.prefix(60)) : chat.title
        return Button { select(chat.id) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title)
                        .font(.body.weight(selected ? .semibold : .regular))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                    if draft {
                        Text("Черновик").font(.caption).foregroundStyle(Orbit.secondary)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold))
                        .foregroundStyle(Orbit.accent).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? Orbit.userBubble : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Удалить чат") { pending = .delete(chat.id, title) }
        .contextMenu {
            Button("Удалить чат", systemImage: "trash", role: .destructive) {
                pending = .delete(chat.id, title)
            }
        }
    }

    private var settings: some View {
        Button(action: onSettings) {
            HStack(spacing: 11) {
                Image(systemName: "gearshape").accessibilityHidden(true)
                Text("Настройки").font(.body.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.medium))
                    .foregroundStyle(Orbit.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 22).padding(.vertical, 8)
            .frame(minHeight: 60).contentShape(Rectangle())
        }
        .overlay(alignment: .top) { Divider().padding(.horizontal, 16) }
        .accessibilityIdentifier("drawer.settings")
    }

    private func select(_ id: UUID?) {
        searching = false
        if id == model.active { onClose(); return }
        if model.running || !model.files.isEmpty {
            pending = .switchChat(id)
        } else {
            navigate(to: id)
        }
    }

    private func navigate(to id: UUID?) {
        if let id {
            model.open(id)
        } else if model.current?.lines.isEmpty != true || !model.draft.isEmpty || !model.files.isEmpty {
            model.newChat()
        }
        onClose()
    }

    // A token arriving during generation must not restart an entire history scan.
    // The key invalidates once more when generation ends; canceled searches never publish.
    private func search(_ key: SearchKey) async {
        guard !key.term.isEmpty else { completed = nil; matches = []; return }
        do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
        let snapshot = model.chats
        let ids = await withTaskGroup(of: Set<UUID>.self) { group -> Set<UUID> in
            group.addTask {
                var result = Set<UUID>()
                for chat in snapshot {
                    if Task.isCancelled { return [] }
                    if chat.title.localizedStandardContains(key.term)
                        || chat.draft.localizedStandardContains(key.term)
                        || chat.lines.contains(where: { !Task.isCancelled && $0.text.localizedStandardContains(key.term) }) {
                        result.insert(chat.id)
                    }
                }
                return result
            }
            return await group.next() ?? []
        }
        guard !Task.isCancelled else { return }
        matches = ids
        completed = key
    }
}
