import Foundation
import SwiftUI

/// A configured provider/model profile. Identity is stable even if the display name changes.
struct ChatModelOption: Identifiable, Hashable {
    let id: UUID
    let title: String
    let detail: String
}

struct ChatConversationModelMenu: View {
    let options: [ChatModelOption]
    let selectedID: UUID?
    let onSelect: (UUID?) -> Void
    let onManage: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var selected: ChatModelOption? { options.first { $0.id == selectedID } }

    var body: some View {
        Menu {
            Button { onSelect(nil) } label: {
                if selectedID == nil { Label("Локальное демо", systemImage: "checkmark") }
                else { Text("Локальное демо") }
            }
            ForEach(options) { option in
                Button { onSelect(option.id) } label: {
                    if option.id == selectedID {
                        Label(title(for: option), systemImage: "checkmark")
                    } else {
                        Text(verbatim: title(for: option))
                    }
                }
            }
            Divider()
            Button("Настроить провайдеров", systemImage: "gearshape", action: onManage)
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .center, spacing: 2) {
                    Text("Модель чата")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Orbit.secondary)
                    Text(verbatim: selected?.title ?? (selectedID == nil ? "Локальное демо" : "Не выбрана"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Orbit.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Orbit.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Модель чата")
        .accessibilityValue(Text(verbatim: selected.map { title(for: $0) } ?? (selectedID == nil ? "Локальное демо" : "Не выбрана")))
        .accessibilityIdentifier("chat.model.menu")
    }

    private func title(for option: ChatModelOption) -> String {
        option.detail.isEmpty ? option.title : "\(option.title) · \(option.detail)"
    }
}

struct ChatAgentRow: Identifiable {
    let id: UUID
    let title: String
    let modelTitle: String
    let messageCount: Int
}

/// A list of separate, manually opened assistant chats. These controls only select/create a
/// record; the integration owns persistence and must not implicitly call a provider.
struct ChatAgentsSheet: View {
    let agents: [ChatAgentRow]
    let activeID: UUID?
    let models: [ChatModelOption]
    let onOpen: (UUID) -> Void
    let onCreate: (String, UUID?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showCreation = false
    @State private var pendingCreation: NewChatAgentDraft?

    private var displayedAgents: [ChatAgentRow] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return agents }
        return agents.filter {
            $0.title.localizedStandardContains(term) || $0.modelTitle.localizedStandardContains(term)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showCreation = true } label: {
                        Label("Создать субагента", systemImage: "plus.circle")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("agents.create")
                } footer: {
                    Text("У каждого субагента отдельный чат и история. Он отвечает, только когда ты отправляешь сообщение в его чате.")
                }
                Section("Твои субагенты") {
                    if displayedAgents.isEmpty {
                        Text(agents.isEmpty ? "Субагентов пока нет." : "По этому запросу ничего не найдено.")
                            .foregroundStyle(Orbit.secondary)
                            .accessibilityIdentifier("agents.empty")
                    }
                    ForEach(displayedAgents) { agent in
                        Button {
                            dismiss()
                            onOpen(agent.id)
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: agent.title)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Orbit.ink)
                                    Text(verbatim: agent.modelTitle)
                                        .font(.footnote)
                                        .foregroundStyle(Orbit.secondary)
                                    Text("Сообщений: \(agent.messageCount)")
                                        .font(.caption)
                                        .foregroundStyle(Orbit.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: activeID == agent.id ? "checkmark" : "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Orbit.accent)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(activeID == agent.id ? .isSelected : [])
                        .accessibilityIdentifier("agents.row.\(agent.id.uuidString)")
                    }
                }
            }
            .navigationTitle("Субагенты")
            .searchable(text: $search, prompt: "Найти субагента")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .tint(Orbit.accent)
        .sheet(isPresented: $showCreation, onDismiss: submitPendingCreation) {
            NewChatAgentForm(models: models) { draft in
                pendingCreation = draft
                showCreation = false
            }
        }
    }

    private func submitPendingCreation() {
        guard let draft = pendingCreation else { return }
        pendingCreation = nil
        dismiss()
        onCreate(draft.title, draft.modelID)
    }
}

private struct NewChatAgentDraft {
    let title: String
    let modelID: UUID?
}

private struct NewChatAgentForm: View {
    let models: [ChatModelOption]
    let onConfirm: (NewChatAgentDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var modelID: UUID?
    @FocusState private var titleFocused: Bool

    private var cleanedTitle: String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Имя") {
                    TextField("Например, Редактор", text: $title)
                        .focused($titleFocused)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .onSubmit { titleFocused = false }
                        .accessibilityIdentifier("agents.create.title")
                }
                Section {
                    Picker("Профиль модели", selection: $modelID) {
                        Text("Локальное демо").tag(UUID?.none)
                        ForEach(models) { option in
                            Text(verbatim: option.detail.isEmpty ? option.title : "\(option.title) · \(option.detail)")
                                .tag(Optional(option.id))
                        }
                    }
                    .accessibilityIdentifier("agents.create.model")
                } footer: {
                    Text("Создание откроет новый чат и не отправит запрос в сеть. Модель можно поменять в этом чате.")
                }
            }
            .navigationTitle("Новый субагент")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        guard !cleanedTitle.isEmpty else { return }
                        onConfirm(NewChatAgentDraft(title: cleanedTitle, modelID: modelID))
                    }
                    .disabled(cleanedTitle.isEmpty)
                    .accessibilityIdentifier("agents.create.confirm")
                }
            }
        }
        .tint(Orbit.accent)
    }
}
