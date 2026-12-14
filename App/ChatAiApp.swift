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
    @GestureState private var openingDistance: CGFloat = 0
    @GestureState private var closingDistance: CGFloat = 0
    @AccessibilityFocusState private var historyControlFocused: Bool
    @State private var showSettings = false
    @State private var showFiles = false
    @State private var confirmSend = false
    @State private var approval: SendApproval?
    @State private var atBottom = true
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showModels = false
    @State private var openSettingsAfterModels = false
    @FocusState private var editing: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = min(332, max(210, geometry.size.width - 48))
            let displacement = showHistory
                ? max(-width, min(0, closingDistance))
                : -width + min(width, openingDistance)
            ZStack(alignment: .leading) {
                VStack(spacing: 0) {
                    header
                    transcript
                        .background { OrbitBackground(subdued: !(model.current?.lines.isEmpty ?? true)) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
                }
                .background(Orbit.canvas.ignoresSafeArea())
                .accessibilityHidden(showHistory)
                .allowsHitTesting(!showHistory)

                if showHistory || openingDistance > 0 {
                    Color.black.opacity(0.30 * Double(1 + displacement / width))
                        .ignoresSafeArea().accessibilityHidden(true)
                        .allowsHitTesting(showHistory)
                        .onTapGesture { setHistory(false) }
                        .transition(.opacity)
                    ChatDrawer(model: model, onClose: { setHistory(false) }, onSettings: {
                        setHistory(false, restoreFocus: false)
                        showSettings = true
                    })
                    .frame(width: width)
                    .contentShape(Rectangle())
                    .offset(x: reduceMotion ? 0 : displacement)
                    .opacity(reduceMotion && !showHistory ? 0 : 1)
                    .allowsHitTesting(showHistory)
                    .accessibilityHidden(!showHistory)
                    .accessibilityAction(.escape) { setHistory(false) }
                    .simultaneousGesture(drawerCloseGesture)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading))
                }
            }
            .coordinateSpace(name: "ChatScreenEdge")
            .simultaneousGesture(drawerOpenGesture)
        }
        .tint(Orbit.accent)
        .sheet(isPresented: $showModels, onDismiss: {
            if openSettingsAfterModels { openSettingsAfterModels = false; showSettings = true }
        }) {
            ModelSheet(model: model) { openSettingsAfterModels = true; showModels = false }
        }
        .sheet(isPresented: $showSettings) { SettingsScreen(model: model) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.plainText, .pdf], allowsMultipleSelection: true) { result in
            switch result { case .success(let urls): model.appendFiles(urls)
            case .failure: model.error = "Не удалось открыть выбранные файлы." }
        }
        .confirmationDialog("Отправить данные?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Отправить") {
                if approval == model.sendApproval { sendAnimated() }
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

    private var historyGestureBlocked: Bool {
        showModels || showSettings || showFiles || confirmSend || model.error != nil
    }

    private var drawerOpenGesture: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .named("ChatScreenEdge"))
            .updating($openingDistance) { drag, distance, _ in
                guard !showHistory, !historyGestureBlocked, !reduceMotion,
                      DrawerGesturePolicy.canOpen(from: Double(drag.startLocation.x),
                                                 dx: Double(drag.translation.width),
                                                 dy: Double(drag.translation.height)) else { return }
                distance = drag.translation.width
            }
            .onEnded { drag in
                guard !showHistory, !historyGestureBlocked,
                      DrawerGesturePolicy.shouldOpen(from: Double(drag.startLocation.x),
                          dx: Double(drag.translation.width), dy: Double(drag.translation.height),
                          predictedX: Double(drag.predictedEndTranslation.width)) else { return }
                setHistory(true)
            }
    }

    private var drawerCloseGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($closingDistance) { drag, distance, _ in
                guard showHistory, !reduceMotion,
                      DrawerGesturePolicy.isClosing(dx: Double(drag.translation.width),
                                                    dy: Double(drag.translation.height)) else { return }
                distance = drag.translation.width
            }
            .onEnded { drag in
                guard DrawerGesturePolicy.shouldClose(dx: Double(drag.translation.width),
                                                      dy: Double(drag.translation.height),
                                                      predictedX: Double(drag.predictedEndTranslation.width)) else { return }
                setHistory(false)
            }
    }

    private func setHistory(_ open: Bool, restoreFocus: Bool = true) {
        guard showHistory != open else { return }
        if open {
            editing = false
            historyControlFocused = false
        }
        withAnimation(reduceMotion ? .easeOut(duration: 0.13) : .easeOut(duration: 0.23)) {
            showHistory = open
        }
        if !open && restoreFocus && UIAccessibility.isVoiceOverRunning {
            historyControlFocused = true
        }
    }

    private func sendAnimated() {
        editing = false
        atBottom = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { model.send() }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Button {
                setHistory(true)
            } label: {
                Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44)
            }.accessibilityLabel("История чатов").accessibilityIdentifier("chat.history").accessibilityFocused($historyControlFocused)
            Spacer(minLength: 0)
            Button {
                editing = false; showModels = true
            } label: {
                HStack(spacing: 7) {
                    VStack(alignment: .center, spacing: 2) {
                        Text("ChatAi").font(.headline.weight(.semibold)).lineLimit(1)
                        Text(model.profile?.name ?? "Локальное демо").font(.caption2)
                            .foregroundStyle(Orbit.secondary).lineLimit(1)
                    }
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        .foregroundStyle(Orbit.secondary)
                }.padding(.horizontal, 8).frame(minHeight: 44)
            }.accessibilityLabel("Выбрать модель, сейчас: \(model.profile?.name ?? "локальное демо")")
            Spacer(minLength: 0)
            Button {
                model.newChat(); atBottom = true
            } label: {
                Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
            }.accessibilityLabel("Новый чат")
            Button {
                editing = false; showSettings = true
            } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44)
            }.accessibilityLabel("Настройки")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .font(.body.weight(.semibold)).foregroundStyle(Orbit.ink).buttonStyle(.plain)
        .background(Orbit.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Orbit.hairline).frame(height: 1) }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if model.current?.lines.isEmpty ?? true { welcome }
                    ForEach(model.current?.lines ?? []) { message in
                        bubble(message)
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 7)))
                    }
                    if let stage = model.stage {
                        Label(stage, systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(Orbit.secondary)
                    }
                    Color.clear.frame(height: 2).id("bottom")
                        .onAppear { atBottom = true }.onDisappear { atBottom = false }
                }.frame(maxWidth: 710).padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: .infinity)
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
        VStack(alignment: .leading, spacing: 16) {
            if !editing {
                OrbitEmblem(size: 75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)
            }
            Text("МЕСТО ДЛЯ МЫСЛЕЙ").font(.caption2.monospaced().weight(.semibold))
                .tracking(2.3).foregroundStyle(Orbit.secondary)
                .accessibilityHidden(true)
            Text("С чего начнём?")
                .font(.system(.largeTitle, design: .serif).weight(.medium))
                .foregroundStyle(Orbit.ink).accessibilityAddTraits(.isHeader)
            Text(model.profile == nil ? "Попробуй демо или подключи свою модель." : "Задай вопрос или приложи документ.")
                .font(.subheadline).foregroundStyle(Orbit.secondary)
            if model.profile == nil {
                Button { editing = false; showSettings = true } label: {
                    Label("Подключить модель", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Orbit.onAccent)
                        .padding(.horizontal, 17).frame(minHeight: 44)
                        .background(Orbit.accent, in: Capsule())
                }.buttonStyle(.plain)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { suggestion("Сравнить", "Сравни эти варианты: "); suggestion("Разобрать", "Помоги разобраться: ") }
                VStack(alignment: .leading, spacing: 8) { suggestion("Сравнить", "Сравни эти варианты: "); suggestion("Разобрать", "Помоги разобраться: ") }
            }.padding(.top, 6)
        }
        .padding(.horizontal, 9).padding(.vertical, 25)
        .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
    }

    private func suggestion(_ label: String, _ input: String) -> some View {
        Button { model.draft = input; editing = true } label: {
            HStack(spacing: 7) {
                Text(label).font(.subheadline.weight(.medium))
                Image(systemName: "arrow.up.left").font(.caption2).foregroundStyle(Orbit.secondary)
            }.padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(Orbit.ink)
                .background(Orbit.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(Orbit.secondary.opacity(0.16), lineWidth: 1) }
        }.buttonStyle(.plain)
    }

    private func bubble(_ line: ChatLine) -> some View {
        let isUser = line.role == "user"
        let current = model.running && model.current?.lines.last?.id == line.id
        return HStack(alignment: .top, spacing: 11) {
            if isUser { Spacer(minLength: 24) }
            if !isUser {
                Image(systemName: "asterisk")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Orbit.onAccent)
                    .frame(width: 27, height: 27)
                    .background(Orbit.accent, in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 7) {
                if !isUser {
                    Text(current ? "Отвечает" : line.note ?? "ChatAi")
                        .font(.caption.weight(.semibold)).foregroundStyle(Orbit.secondary)
                        .lineLimit(2)
                }
                Group {
                    if line.text.isEmpty && current {
                        TypingPulse()
                            .transition(reduceMotion ? .identity : .opacity)
                    } else {
                        Text(verbatim: line.text)
                            .font(.body)
                            .foregroundStyle(Orbit.ink).lineSpacing(4)
                            .textSelection(.enabled)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }.animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: line.text.isEmpty)
                if current && !line.text.isEmpty { TypingPulse(compact: true).accessibilityHidden(true) }
                ForEach(line.links) { link in Link(link.title, destination: link.url).font(.caption) }
            }
            .padding(.horizontal, isUser ? 15 : 0).padding(.vertical, isUser ? 11 : 2)
            .background(isUser ? Orbit.userBubble : Color.clear, in: RoundedRectangle(cornerRadius: 17))
            .contextMenu {
                if !line.text.isEmpty {
                    Button("Копировать", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text }
                }
                if isUser {
                    Button("В черновик", systemImage: "pencil") { model.draft = line.text; editing = true }
                }
            }
            if !isUser { Spacer(minLength: 0) }
        }.frame(maxWidth: .infinity)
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
            TextField("Напиши сообщение…", text: Binding(get: { model.draft }, set: { model.draft = String($0.prefix(24_000)) }), axis: .vertical)
                .lineLimit(1...5).padding(.horizontal, 14).padding(.top, 12)
                .focused($editing).foregroundStyle(Orbit.ink)
            HStack(spacing: 4) {
                Menu {
                    Button("Прикрепить файл", systemImage: "paperclip") { showFiles = true }
                    Toggle("Глубокое мышление", isOn: $model.thinking).disabled(!(model.profile?.kind.supportsReasoning ?? false))
                    Toggle("Веб-поиск", isOn: $model.web).disabled(!(model.profile?.kind.supportsWebSearch ?? false))
                    Toggle("Два субагента", isOn: $model.team).disabled(model.profile == nil)
                } label: {
                    Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 44, height: 44)
                        .foregroundStyle(Orbit.ink)
                }.accessibilityLabel("Вложения и инструменты")
                Spacer(minLength: 2)
                Button {
                    if model.running { model.stop() }
                    else if model.profile != nil { approval = model.sendApproval; confirmSend = true }
                    else { sendAnimated() }
                } label: {
                    Image(systemName: model.running ? "stop.fill" : "arrow.up")
                        .font(.headline).foregroundStyle(Orbit.onAccent)
                        .frame(width: 44, height: 44)
                        .background(Orbit.accent, in: Circle())
                        .opacity(!model.running && model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.files.isEmpty ? 0.45 : 1)
                }
                .disabled(!model.running && model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.files.isEmpty)
                .accessibilityLabel(model.running ? "Остановить" : "Отправить")
            }.padding(.horizontal, 5)
            if model.thinking || model.web || model.team {
                Text([model.thinking ? "Глубоко" : nil, model.web ? "Веб" : nil, model.team ? "Агенты ×2" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Orbit.secondary).padding(.horizontal, 10)
            }
        }
        .padding(5).background { OrbitPanel(cornerRadius: 22) }
        .frame(maxWidth: 710).padding(.horizontal, 14).padding(.bottom, 7)
        .frame(maxWidth: .infinity)
        .background(Orbit.canvas)
    }
}

struct TypingPulse: View {
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion || scenePhase != .active)) { tick in
            let time = tick.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3) { index in
                    let phase = time * 6.0 - Double(index) * 0.9
                    let strength = reduceMotion ? 0.65 : 0.60 + 0.36 * sin(phase)
                    Circle().fill(Orbit.accent)
                        .frame(width: compact ? 4 : 6, height: compact ? 4 : 6)
                        .opacity(strength)
                        .offset(y: reduceMotion || compact ? 0 : -max(0, sin(phase)) * 3)
                }
            }.frame(height: compact ? 9 : 18, alignment: .center)
        }.accessibilityLabel("ИИ печатает")
    }
}

struct ModelSheet: View {
    let model: ChatState
    let manage: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choose(nil) } label: {
                        modelRow("Локальное демо", subtitle: "Без сети и ключа", selected: model.selected == nil)
                    }
                    ForEach(model.profiles) { profile in
                        Button { choose(profile.id) } label: {
                            modelRow(profile.name, subtitle: profile.model.isEmpty ? "Модель не выбрана" : profile.model, selected: profile.id == model.selected)
                        }
                    }
                }
                Section { Button("Управлять провайдерами", action: manage).frame(minHeight: 44) }
            }
            .navigationTitle("Модели").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } } }
        }
    }

    private func modelRow(_ title: String, subtitle: String, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(Orbit.ink)
                Text(subtitle).font(.caption).foregroundStyle(Orbit.secondary).lineLimit(2)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").accessibilityLabel("Выбрана") }
        }.frame(minHeight: 44)
    }

    private func choose(_ id: UUID?) {
        model.select(id); model.thinking = false; model.web = false
        if id == nil { model.team = false }
        dismiss()
    }
}

struct SettingsScreen: View {
    let model: ChatState
    @Environment(\.dismiss) private var dismiss
    @State private var removal: ProviderConfig?

    var body: some View {
        NavigationStack {
            List {
                Section("Подключение") {
                    NavigationLink {
                        EditProvider(model: model, config: ProviderConfig(kind: .custom))
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Свой API")
                                Text("Указать Base URL и ключ").font(.caption).foregroundStyle(Orbit.secondary)
                            }
                        } icon: { Image(systemName: "link") }.frame(minHeight: 44)
                    }.accessibilityIdentifier("settings.custom")
                    NavigationLink {
                        List(ProviderKind.allCases.filter { $0 != .custom }) { kind in
                            NavigationLink(kind.title) { EditProvider(model: model, config: ProviderConfig(kind: kind)) }
                                .frame(minHeight: 44)
                        }.navigationTitle("Провайдеры")
                    } label: {
                        Label("Готовые провайдеры", systemImage: "square.stack").frame(minHeight: 44)
                    }
                }
                if !model.profiles.isEmpty {
                    Section("Мои подключения") {
                        ForEach(model.profiles) { profile in
                            NavigationLink {
                                EditProvider(model: model, config: profile)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.name)
                                    Text(profile.kind == .custom ? profile.baseURL : profile.model)
                                        .font(.caption).foregroundStyle(Orbit.secondary).lineLimit(2)
                                }.frame(minHeight: 44)
                            }.swipeActions {
                                Button("Удалить", role: .destructive) { removal = profile }
                            }
                        }
                    }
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
        Form {
            if config.kind == .custom {
                Section {
                    TextField("https://api.example.com/v1", text: $config.baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.body.monospaced()).accessibilityLabel("Base URL").accessibilityIdentifier("provider.baseURL")
                } header: { Text("Base URL") } footer: {
                    Text("Можно вставить адрес сервера, /v1 или полный адрес /chat/completions. Соединение только по HTTPS.")
                }
            }
            Section("Профиль") {
                TextField("Название", text: $config.name).accessibilityIdentifier("provider.name")
                if config.kind != .custom {
                    Text(config.baseURL).font(.footnote).foregroundStyle(Orbit.secondary).textSelection(.enabled)
                }
                SecureField("API-ключ", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("provider.key")
            }
            Section {
                TextField("ID модели", text: $config.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !models.isEmpty {
                    NavigationLink("Выбрать из списка") {
                        List(Array(Set(models)).sorted().prefix(120), id: \.self) { entry in
                            Button {
                                config.model = entry
                                status = "Выбрана модель: " + entry
                            } label: {
                                HStack {
                                    Text(entry).foregroundStyle(Orbit.ink)
                                    Spacer()
                                    if config.model == entry { Image(systemName: "checkmark") }
                                }
                            }
                        }.navigationTitle("Модели")
                    }.frame(minHeight: 44)
                }
                Button(checking ? "Проверяю…" : "Загрузить модели") { test() }
                    .disabled(checking).frame(minHeight: 44)
            } header: { Text("Модель") } footer: { Text("Можно загрузить список без ID или ввести его вручную. Модель можно выбрать позже.") }
            Section {
                Button("Сохранить профиль") {
                    do { try model.storeProfile(config, key: key); dismiss() }
                    catch { status = error.localizedDescription }
                }.fontWeight(.semibold).frame(minHeight: 44).accessibilityIdentifier("provider.save")
                if let status { Text(status).font(.footnote).foregroundStyle(Orbit.secondary).accessibilityLabel(status) }
            } footer: { Text("Профиль можно сохранить без ключа. Для проверки и чата добавь ключ; он хранится в Keychain.") }
        }
        .navigationTitle(config.kind == .custom ? "Свой API" : config.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { checkTask?.cancel() }
        .onChange(of: config.baseURL) { _, _ in
            models = []; status = nil; checkTask?.cancel()
        }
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
                let found = try await ProviderClient.models(config: current, apiKey: secret)
                guard !Task.isCancelled else { return }
                models = found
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
