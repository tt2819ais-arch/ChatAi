import SwiftUI
import ChatCore
import UniformTypeIdentifiers

@MainActor
struct ChatSkillSheet: View {
    let model: ChatState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatSkillLibrary(model: model)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }
}

@MainActor
struct ChatSkillLibrary: View {
    let model: ChatState
    @State private var importing = false
    @State private var failure: String?
    @State private var removal: ChatSkill?

    var body: some View {
        List {
            Section {
                Button("Импортировать JSON из «Файлов»", systemImage: "square.and.arrow.down") { importing = true }
            } footer: {
                Text("Можно включать несколько пакетов для текущего чата. Они добавляют инструкции к запросу. Скрипты и произвольные интернет-подключения не импортируются.")
            }
            if model.skills.isEmpty {
                Text("Нет импортированных пакетов").foregroundStyle(.secondary)
            } else {
                Section("Для этого чата") {
                    ForEach(model.skills) { skill in
                        NavigationLink {
                            detail(skill)
                        } label: {
                            LabeledContent {
                                if model.skillIDs.contains(skill.id) {
                                    Image(systemName: "checkmark.circle.fill").accessibilityLabel("Включён")
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(skill.name).font(.body.weight(.semibold))
                                    Text(skill.kind == .plugin ? "Плагин" : "Скилл").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Удалить", role: .destructive) { removal = skill }
                        }
                    }
                }
            }
        }
        .navigationTitle("Плагины и скиллы")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { try model.importSkill(result.get()) }
            catch { failure = error.localizedDescription }
        }
        .confirmationDialog("Удалить пакет?", isPresented: Binding(get: { removal != nil },
            set: { if !$0 { removal = nil } }), titleVisibility: .visible, presenting: removal) { skill in
                Button("Удалить \(skill.name)", role: .destructive) { model.removeSkill(skill.id) }
                Button("Отмена", role: .cancel) {}
        } message: { _ in Text("Пакет будет выключен во всех чатах.") }
        .alert("Не удалось импортировать", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("ОК", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func detail(_ skill: ChatSkill) -> some View {
        Form {
            Section("Инструкции пакета") {
                Text(verbatim: skill.instructions).textSelection(.enabled)
                if skill.tools.contains(.webSearch) {
                    Label("Требует веб-поиск", systemImage: "globe")
                }
            }
            Section {
                Toggle("Включить в этом чате", isOn: Binding(
                    get: { model.skillIDs.contains(skill.id) },
                    set: { model.setSkill(skill.id, selected: $0) }
                ))
            } footer: {
                Text("Включай только проверенные инструкции. Пакет не получает ключи и не может сам включить веб-поиск.")
            }
        }.navigationTitle(skill.name).navigationBarTitleDisplayMode(.inline)
    }
}

struct SearchKeySettings: View {
    @State private var key = ""
    @State private var status: String?
    @State private var stored = false

    var body: some View {
        Form {
            Section {
                SecureField("API-ключ Brave Search", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Сохранить ключ") {
                    let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty, clean.utf8.count <= 512,
                          clean.utf8.allSatisfy({ (33...126).contains($0) }) else {
                        status = "Проверь формат ключа."; return
                    }
                    do {
                        try APIKeyStore.save(clean, for: ProviderClient.searchKeyProfile)
                        stored = true; key = ""; status = "Ключ сохранён."
                    } catch { status = error.localizedDescription }
                }.disabled(key.isEmpty)
                if stored {
                    Button("Удалить ключ", role: .destructive) {
                        do {
                            try APIKeyStore.delete(for: ProviderClient.searchKeyProfile)
                            stored = false; status = "Ключ удалён."
                        } catch { status = error.localizedDescription }
                    }
                }
                if let status { Text(status).font(.footnote) }
            } header: {
                Text("Brave Search")
            } footer: {
                Text("Для моделей без встроенного веб-поиска ChatAi отправляет в Brave до 256 символов текущего запроса. Вложения и история в Brave не отправляются. Ключ хранится в Keychain.")
            }
        }.navigationTitle("Веб-поиск")
            .onAppear { stored = (try? APIKeyStore.load(for: ProviderClient.searchKeyProfile)) != nil }
    }
}
