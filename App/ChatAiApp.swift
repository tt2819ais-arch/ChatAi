import SwiftUI
import ChatCore
import UniformTypeIdentifiers
import UIKit

@main
struct ChatAiApp: App {
    var body: some Scene { WindowGroup { ChatScreen() } }
}

struct ChatScreen: View {
    @State private var model = ChatState()
    @State private var showHistory = false
    @State private var showSettings = false
    @State private var showFiles = false
    @State private var confirmSend = false
    @State private var approval: SendApproval?
    @State private var atBottom = true
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            transcript
                .background { OrbitBackground(subdued: !(model.current?.lines.isEmpty ?? true)) }
                .safeAreaInset(edge: .bottom, spacing: 0) { composer }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { editing = false; showHistory = true } label: { Image(systemName: "clock").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityLabel("История")
                    }
                    ToolbarItem(placement: .principal) { picker }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { model.newChat(); atBottom = true } label: {
                            Image(systemName: "square.and.pencil").frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel("Новый чат")
                    }
                }
        }
        .tint(Orbit.accent)
        .sheet(isPresented: $showHistory) { HistorySheet(model: model) }
        .sheet(isPresented: $showSettings) { SettingsScreen(model: model) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.plainText, .pdf], allowsMultipleSelection: true) { result in
            switch result { case .success(let urls): model.appendFiles(urls)
            case .failure: model.error = "Не удалось открыть выбранные файлы." }
        }
        .confirmationDialog("Отправить данные?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Отправить") {
                if approval == model.sendApproval { model.send() }
                else { model.error = "Черновик, получатель или вложения изменились. Проверь их и повтори отправку." }
                approval = nil
            }
            Button("Отмена", role: .cancel) { approval = nil }
        } message: {
            Text(consentText)
        }
        .alert("ChatAi", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("ОК", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onChange(of: phase) { _, value in if value == .background { model.stop(); model.cancelImport(); model.save(immediate: true) } }
    }

    private var consentText: String {
        var message = "Текст и недавняя история будут отправлены в \(URL(string: model.profile?.baseURL ?? "")?.host ?? "выбранный API")."
        if !model.files.isEmpty { message += " Также будет отправлен извлечённый текст из \(model.files.count) файла(ов)." }
        if model.team { message += " Два помощника и итоговый ответ сделают до трёх запросов. Провайдер может списать средства за каждый." }
        if model.web { message += " Веб-поиск использует запрос и может обращаться к внешним источникам." }
        return message
    }

    private var picker: some View {
        Menu {
            Button("Локальное демо") { model.select(nil); model.thinking = false; model.web = false; model.team = false }
            ForEach(model.profiles) { profile in
                Button { model.select(profile.id); model.thinking = false; model.web = false } label: {
                    if model.selected == profile.id { Label(profile.name, systemImage: "checkmark") }
                    else { Text(profile.name) }
                }
            }
            Button("Настройки и провайдеры", systemImage: "gearshape") { editing = false; showSettings = true }
        } label: {
            VStack(spacing: 2) {
                Text(model.profile?.name ?? "ChatAi").font(.headline).lineLimit(1)
                HStack(spacing: 4) {
                    Text(model.profile?.model ?? "Локальное демо").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.caption).foregroundStyle(Orbit.secondary)
            }.frame(maxWidth: 170, minHeight: 44)
        }.accessibilityLabel("Модель: \(model.profile?.name ?? "Локальное демо")")
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if model.current?.lines.isEmpty ?? true { welcome }
                    ForEach(model.current?.lines ?? []) { message in bubble(message) }
                    if let stage = model.stage {
                        Label(stage, systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(Orbit.secondary)
                    }
                    Color.clear.frame(height: 2).id("bottom")
                        .onAppear { atBottom = true }.onDisappear { atBottom = false }
                }.frame(maxWidth: 760).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.active) { _, _ in
                atBottom = true
                scroll.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: model.current?.lines.last?.text) { _, _ in
                if atBottom { scroll.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: model.current?.lines.count) { _, _ in
                if atBottom { scroll.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom {
                    Button { scroll.scrollTo("bottom", anchor: .bottom); atBottom = true } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            .foregroundStyle(Orbit.onAccent).background(Orbit.accent, in: Circle())
                    }.accessibilityLabel("К последнему сообщению").padding(16)
                }
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            if !editing { OrbitEmblem() }
            Text("Что сделаем?").font(.title2.bold()).foregroundStyle(Orbit.ink)
            Text(model.profile == nil ? "Демо работает без сети. Для настоящего чата подключи свой API-ключ." : "Спроси что угодно или добавь документ.")
                .font(.subheadline).foregroundStyle(Orbit.secondary).multilineTextAlignment(.center)
            if model.profile == nil {
                Button("Добавить провайдера") { showSettings = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            ForEach(["Сравни два варианта", "Помоги разобраться с задачей", "Составь пошаговый план"], id: \.self) { suggestion in
                Button { model.draft = suggestion + ": "; editing = true } label: {
                    Label(suggestion, systemImage: "sparkle").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                        .background(Orbit.surface, in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
        }.frame(maxWidth: 480).padding(.vertical, 18).frame(maxWidth: .infinity).padding(.top, 24)
    }

    private func bubble(_ line: ChatLine) -> some View {
        HStack {
            if line.role == "user" { Spacer(minLength: 20) }
            VStack(alignment: .leading, spacing: 8) {
                if let note = line.note {
                    Text(note).font(.caption).foregroundStyle(Orbit.secondary)
                }
                if line.text.isEmpty {
                    ProgressView().accessibilityLabel("Ожидание ответа")
                } else {
                    Text(verbatim: line.text)
                        .foregroundStyle(Orbit.ink).textSelection(.enabled)
                }
                ForEach(line.links) { link in Link(link.title, destination: link.url).font(.caption) }
            }.padding(14).background(line.role == "user" ? Orbit.userBubble : Orbit.surface, in: RoundedRectangle(cornerRadius: 18))
                .contextMenu {
                    Button("Копировать", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
                    if line.role == "user" {
                        Button("Вернуть в черновик", systemImage: "pencil") { model.draft = line.text; editing = true }
                    }
                }
            if line.role != "user" { Spacer(minLength: 0) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(model.files) { file in
                            Button {
                                model.files.removeAll { $0.id == file.id }
                            } label: {
                                Label(file.name, systemImage: "xmark.circle")
                                    .font(.caption).lineLimit(1).frame(maxWidth: 190, minHeight: 44)
                            }.accessibilityLabel("Убрать \(file.name)")
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Button { showFiles = true } label: { Image(systemName: "paperclip").frame(width: 44, height: 44) }
                    .accessibilityLabel("Прикрепить файл")
                Menu {
                    Toggle("Глубокое мышление", isOn: $model.thinking).disabled(!(model.profile?.kind.supportsReasoning ?? false))
                    Toggle("Веб-поиск", isOn: $model.web).disabled(!(model.profile?.kind.supportsWebSearch ?? false))
                    Toggle("Два субагента", isOn: $model.team).disabled(model.profile == nil)
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }.accessibilityLabel("Инструменты")
                TextField("Сообщение", text: Binding(get: { model.draft }, set: { model.draft = String($0.prefix(24_000)) }), axis: .vertical)
                    .lineLimit(1...6).padding(.vertical, 10).focused($editing).foregroundStyle(Orbit.ink)
                Button {
                    if model.running { model.stop() }
                    else if model.profile != nil { approval = model.sendApproval; confirmSend = true }
                    else { model.send() }
                } label: {
                    Image(systemName: model.running ? "stop.fill" : "arrow.up")
                        .font(.headline).foregroundStyle(Orbit.onAccent)
                        .frame(width: 44, height: 44)
                        .background(Orbit.accent, in: Circle())
                }
                .disabled(!model.running && model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.files.isEmpty)
                .accessibilityLabel(model.running ? "Остановить" : "Отправить")
            }
            if model.thinking || model.web || model.team {
                Text([model.thinking ? "Глубоко" : nil, model.web ? "Веб" : nil, model.team ? "Агенты ×2" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Orbit.secondary).padding(.horizontal, 10)
            }
        }
        .padding(8).background(Orbit.surface, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 10).padding(.bottom, 5)
        .background(Orbit.canvas)
    }
}

struct HistorySheet: View {
    let model: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var removing: UUID?

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.chats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.lines.contains { $0.text.localizedCaseInsensitiveContains(query) } }) { chat in
                    Button { model.open(chat.id); dismiss() } label: {
                        HStack {
                            Text(chat.title).lineLimit(2)
                            if model.active == chat.id { Spacer(); Image(systemName: "checkmark") }
                        }.frame(minHeight: 44)
                    }.swipeActions {
                        Button("Удалить", role: .destructive) { removing = chat.id }
                    }
                }
            }.searchable(text: $query, prompt: "Поиск по чатам")
                .navigationTitle("История")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Новый чат") { model.newChat(); dismiss() } }
                }
        }
        .confirmationDialog("Удалить этот чат?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let removing { model.deleteChat(removing) }; removing = nil }
            Button("Отмена", role: .cancel) { removing = nil }
        }
    }
}

struct SettingsScreen: View {
    let model: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var edit: ProviderConfig?
    @State private var removal: ProviderConfig?

    var body: some View {
        NavigationStack {
            List {
                Section("Провайдеры") {
                    ForEach(model.profiles) { profile in
                        Button { edit = profile } label: {
                            VStack(alignment: .leading) {
                                Text(profile.name)
                                Text(profile.model).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }.frame(minHeight: 44)
                        }.swipeActions {
                            Button("Удалить", role: .destructive) { removal = profile }
                        }
                    }
                    Menu("Добавить провайдера") {
                        ForEach(ProviderKind.allCases) { kind in
                            Button(kind.title) { edit = ProviderConfig(kind: kind) }
                        }
                    }.frame(minHeight: 44)
                }
                Section("Инструменты") {
                    NavigationLink("Найти плагины") { PluginCatalogScreen() }
                    Text("Поисковая фраза отправляется в публичный MCP Registry. Карточки не устанавливаются и не исполняются приложением.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Приватность") {
                    Text("Переписка хранится на устройстве. API-ключи хранятся отдельно в Keychain. В демо запросы не отправляются.")
                        .font(.footnote)
                }
            }.navigationTitle("Настройки")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .sheet(item: $edit) { config in EditProvider(model: model, config: config) }
        .confirmationDialog("Удалить профиль и API-ключ?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let removal {
                    do { try model.removeProfile(removal) } catch { model.error = error.localizedDescription }
                }
                removal = nil
            }
            Button("Отмена", role: .cancel) { removal = nil }
        }
    }
}

struct EditProvider: View {
    let model: ChatState
    @State var config: ProviderConfig
    @State private var key = ""
    @State private var status: String?
    @State private var checking = false
    @State private var models: [String] = []
    @State private var checkTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(config.kind.title) {
                    TextField("Название профиля", text: $config.name)
                    if config.kind == .custom {
                        TextField("HTTPS URL", text: $config.baseURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else { Text(config.baseURL).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                    SecureField("API-ключ", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("ID модели", text: $config.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !models.isEmpty {
                        Menu("Выбрать доступную модель") { ForEach(Array(models.prefix(120)), id: \.self) { entry in Button(entry) { config.model = entry } } }
                    }
                }
                Section {
                    Button(checking ? "Проверяю…" : "Запросить список моделей") { test() }.disabled(checking)
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                } footer: { Text("Ключ отправляется только на указанный адрес API. Если список моделей недоступен, введи ID вручную.") }
            }
            .navigationTitle("Профиль")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        do { try model.storeProfile(config, key: key); dismiss() }
                        catch { status = error.localizedDescription }
                    }.disabled(config.name.trimmingCharacters(in: .whitespaces).isEmpty || config.model.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }.onDisappear { checkTask?.cancel() }
    }

    private func test() {
        checking = true; status = nil
        let current = config
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        checkTask = Task {
            defer { checking = false }
            do {
                let secret = typed.isEmpty ? try APIKeyStore.load(for: current) ?? "" : typed
                guard !secret.isEmpty else { throw UXError.message("Добавь API-ключ.") }
                models = try await ProviderClient.models(config: current, apiKey: secret)
                status = models.isEmpty ? "API ответил, но список моделей пуст." : "Доступно моделей: \(models.count)"
            } catch is CancellationError {} catch { status = error.localizedDescription }
        }
    }
}

struct PluginCatalogScreen: View {
    @State private var query = ""
    @State private var rows: [CatalogEntry] = []
    @State private var notice: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        List {
            if let notice { Text(notice).foregroundStyle(.secondary) }
            ForEach(rows.indices, id: \.self) { index in
                let entry = rows[index]
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.name).font(.headline)
                    if let version = entry.version { Text(version).font(.caption).foregroundStyle(.secondary) }
                    if !entry.description.isEmpty { Text(entry.description).font(.subheadline) }
                    if let url = entry.website { Link(url.host ?? "Открыть сайт", destination: url) }
                }.padding(.vertical, 4)
            }
        }.navigationTitle("Каталог MCP")
            .searchable(text: $query, prompt: "Название или описание")
            .onSubmit(of: .search) {
                task?.cancel()
                let term = query
                notice = "Поиск публичных карточек…"
                task = Task {
                    do {
                        let found = try await ChatTools().searchCatalog(term)
                        guard !Task.isCancelled else { return }
                        rows = found
                        notice = found.isEmpty ? "Ничего не найдено." : nil
                    } catch is CancellationError {} catch { notice = error.localizedDescription; rows = [] }
                }
            }.onDisappear { task?.cancel() }
}
}
