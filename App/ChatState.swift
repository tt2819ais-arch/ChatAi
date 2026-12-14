import SwiftUI
import ChatCore
import UniformTypeIdentifiers
import PDFKit

struct ChatLine: Codable, Identifiable, Sendable {
    var id = UUID()
    var role: String
    var text: String
    var note: String?
    var links: [ChatLink] = []
    var isModelResponse: Bool?
    var toolLog: [String]?
    var usage: ChatUsage?
    var originalPrompt: String?
}

struct ChatUsage: Codable, Sendable {
    var input: Int
    var output: Int
    var estimatedUSD: Double?
    var label: String {
        let tokens = "\(input.formatted()) вход. · \(output.formatted()) исх. токенов"
        guard let estimatedUSD else { return tokens }
        return tokens + " · ≈ " + estimatedUSD.formatted(.currency(code: "USD").precision(.fractionLength(2...6)))
    }
}

struct ChatLink: Codable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var url: URL
}

struct ChatThread: Codable, Identifiable, Sendable {
    var id = UUID()
    var title = "Новый чат"
    var lines: [ChatLine] = []
    var draft = ""
    var modelChoice: ThreadModelChoice?
    var agentName: String?
    var reasoningEnabled: Bool?
    var webEnabled: Bool?
    var skillIDs: Set<UUID>?
    var presetInstructions: String?
}

enum ThreadModelChoice: Codable, Equatable, Sendable {
    case demo
    case profile(UUID)
}

struct TextAttachment: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let text: String

    static func load(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, (1...20_000_000).contains(size) else {
            throw UXError.message("Выбери непустой файл размером до 20 МБ.")
        }
        let raw: String
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw UXError.message("PDF повреждён или защищён паролем.")
            }
            var parts: [String] = []
            var remaining = 30_000
            for i in 0..<min(pdf.pageCount, 40) {
                try Task.checkCancellation()
                guard remaining > 0 else { break }
                if let value = pdf.page(at: i)?.string {
                    let chunk = String(value.prefix(remaining))
                    parts.append(chunk)
                    remaining -= chunk.count
                }
            }
            raw = parts.joined(separator: "\n")
        } else {
            let reader = try FileHandle(forReadingFrom: url)
            defer { try? reader.close() }
            let data = try reader.read(upToCount: 262_144) ?? Data()
            raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard !raw.contains("\0") else { throw UXError.message("Файл не похож на текстовый.") }
        }
        let text = String(raw.prefix(30_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw UXError.message("Нет извлекаемого текста. Скан без текстового слоя не поддерживается.") }
        return Self(name: url.lastPathComponent, text: text)
    }
}

enum UXError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let message) = self { return message }; return nil }
}

@MainActor @Observable
final class ChatState {
    var chats: [ChatThread] = []
    var profiles: [ProviderConfig] = []
    var active: UUID = UUID()
    private var defaultProfileID: UUID?
    var selected: UUID? {
        switch current?.modelChoice {
        case .some(.demo): nil
        case .some(.profile(let id)): id
        case .none: defaultProfileID
        }
    }
    var skills: [ChatSkill] = []
    var presets: [ChatPresetRow] = []
    var skillIDs: Set<UUID> { current?.skillIDs ?? [] }
    var agents: [ChatThread] { chats.filter { $0.agentName != nil } }
    var files: [TextAttachment] = []
    var thinking: Bool {
        get { current?.reasoningEnabled == true }
        set { mutate(active) { $0.reasoningEnabled = newValue }; save() }
    }
    var web: Bool {
        get { current?.webEnabled == true }
        set { mutate(active) { $0.webEnabled = newValue }; save() }
    }
    var error: String?
    var stage: String?
    var running: Bool { generation != nil }
    var current: ChatThread? { chats.first { $0.id == active } }
    var profile: ProviderConfig? { profiles.first { $0.id == selected } }

    private var generation: UUID?
    private var importTask: Task<Void, Never>?
    private var importToken: UUID?
    private var historyReadFailed = false
    private var worker: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private let disk = DiskStore()

    init() {
        do {
            if let saved = try DiskStore.read() {
                chats = saved.chats
                profiles = saved.profiles
                active = saved.active
                defaultProfileID = saved.selected
                skills = saved.skills ?? []
                presets = saved.presets ?? []
                for i in chats.indices where chats[i].modelChoice == nil {
                    chats[i].modelChoice = defaultProfileID.map(ThreadModelChoice.profile) ?? .demo
                }
            }
        } catch { historyReadFailed = true; self.error = "Не удалось открыть историю. Автосохранение выключено, чтобы не перезаписать файл." }
        if !chats.contains(where: { $0.id == active }) {
            let first = ChatThread(modelChoice: defaultProfileID.map(ThreadModelChoice.profile) ?? .demo); chats.insert(first, at: 0); active = first.id
        }
    }

    var draft: String {
        get { current?.draft ?? "" }
        set { mutate(active) { $0.draft = newValue }; save() }
    }

    func open(_ id: UUID) { guard id != active, chats.contains(where: { $0.id == id }) else { return }; stop(); cancelImport(); active = id; files = []; save() }
    func newChat() {
        let next = ChatThread(modelChoice: selected.map(ThreadModelChoice.profile) ?? .demo)
        chats.insert(next, at: 0); open(next.id)
    }
    func newAgent(name: String, profileID: UUID?) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !name.isEmpty else { return }
        let next = ChatThread(title: name, modelChoice: profileID.map(ThreadModelChoice.profile) ?? .demo, agentName: name)
        chats.insert(next, at: 0); open(next.id)
    }
    func modelTitle(for thread: ChatThread) -> String {
        guard case .profile(let id) = thread.modelChoice,
              let profile = profiles.first(where: { $0.id == id }) else { return "Локальное демо" }
        return profile.model.isEmpty ? profile.name : profile.model
    }
    func setSkill(_ id: UUID, selected: Bool) {
        var ids = skillIDs
        if selected {
            ids.insert(id)
            do { _ = try ChatSkillSet.validatedSelection(from: skills, ids: ids) }
            catch { self.error = error.localizedDescription; return }
        } else { ids.remove(id) }
        mutate(active) { $0.skillIDs = ids }
        save()
    }
    func importSkill(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize,
              size > 0, size <= ChatSkillSet.maximumManifestBytes else {
            throw UXError.message("Нужен непустой JSON-манифест допустимого размера.")
        }
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        let data = try reader.read(upToCount: ChatSkillSet.maximumManifestBytes + 1) ?? Data()
        let skill = try ChatSkillSet.importManifest(data)
        guard !skills.contains(where: { $0.id == skill.id }) else {
            throw UXError.message("Пакет с таким ID уже импортирован. Удали прежний, чтобы обновить его.")
        }
        skills.append(skill)
        save()
    }
    func removeSkill(_ id: UUID) {
        skills.removeAll { $0.id == id }
        for i in chats.indices { chats[i].skillIDs?.remove(id) }
        for i in presets.indices { presets[i].enabledSkillIDs.remove(id.uuidString) }
        save()
    }
    func deleteChat(_ id: UUID) {
        if active == id { stop(); cancelImport(); files = [] }
        chats.removeAll { $0.id == id }
        if active == id { if let first = chats.first { active = first.id } else { newChat() } }
        save()
    }

    func storeProfile(_ proposal: ProviderConfig, key: String) throws {
        var next = proposal
        next.baseURL = try ProviderClient.normalizedBaseURL(for: proposal)
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.name.isEmpty { next.name = next.kind.title }
        next.model = next.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard [next.inputPricePerMillion, next.outputPricePerMillion].compactMap({ $0 })
            .allSatisfy({ $0.isFinite && (0...1_000_000).contains($0) }) else {
            throw UXError.message("Тариф должен быть неотрицательным числом до 1 000 000.")
        }
        if !next.model.isEmpty { try ProviderClient.validate(config: next) }
        let previous = profiles.first { $0.id == next.id }
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            try APIKeyStore.save(clean, for: next)
        }
        if let previous, let oldURL = try? ProviderClient.normalizedBaseURL(for: previous),
           oldURL != next.baseURL, !profiles.contains(where: {
               $0.id != previous.id && $0.kind == previous.kind && (try? ProviderClient.normalizedBaseURL(for: $0)) == oldURL
           }) {
            try? APIKeyStore.delete(for: previous)
        }
        stop()
        profiles.removeAll { $0.id == next.id }
        profiles.append(next); select(next.id); save()
    }

    func selectModel(_ modelID: String, from source: ProviderConfig) throws {
        guard let source = profiles.first(where: { $0.id == source.id }) else {
            throw UXError.message("Профиль больше не доступен.")
        }
        if let existing = profiles.first(where: { $0.kind == source.kind && $0.baseURL == source.baseURL && $0.model == modelID }) {
            select(existing.id)
            return
        }
        var copied = source
        copied.id = UUID()
        copied.model = modelID
        copied.customReasoningEnabled = false
        copied.inputPricePerMillion = nil
        copied.outputPricePerMillion = nil
        try storeProfile(copied, key: "")
    }
    
    func removeProfile(_ profile: ProviderConfig) throws {
        if selected == profile.id { stop() }
        let url = try ProviderClient.normalizedBaseURL(for: profile)
        if !profiles.contains(where: {
            $0.id != profile.id && $0.kind == profile.kind && (try? ProviderClient.normalizedBaseURL(for: $0)) == url
        }) { try APIKeyStore.delete(for: profile) }
        profiles.removeAll { $0.id == profile.id }
        if defaultProfileID == profile.id { defaultProfileID = nil }
        for i in chats.indices where chats[i].modelChoice == .profile(profile.id) {
            chats[i].modelChoice = .demo
            chats[i].reasoningEnabled = false
            chats[i].webEnabled = false
        }
        save()
    }

    func select(_ id: UUID?) {
        guard selected != id else { return }
        stop()
        mutate(active) {
            $0.modelChoice = id.map(ThreadModelChoice.profile) ?? .demo
            $0.reasoningEnabled = false
            $0.webEnabled = false
        }
        save()
    }

    func branch(at lineID: UUID, edit: Bool) {
        guard let source = current, let index = source.lines.firstIndex(where: { $0.id == lineID }),
              !edit || source.lines[index].role == "user" else { return }
        let end = edit ? index : index + 1
        let next = ChatThread(title: String((source.title + " · Ветка").prefix(70)),
            lines: Array(source.lines.prefix(end)),
            draft: edit ? source.lines[index].originalPrompt ?? source.lines[index].text : "",
            modelChoice: source.modelChoice, reasoningEnabled: source.reasoningEnabled,
            webEnabled: source.webEnabled, skillIDs: source.skillIDs, presetInstructions: source.presetInstructions)
        chats.insert(next, at: 0); open(next.id)
    }

    func savePreset(_ value: ChatPresetRow) {
        presets.removeAll { $0.id == value.id }
        presets.append(value)
        save()
    }
    func deletePreset(_ id: UUID) { presets.removeAll { $0.id == id }; save() }
    func applyPreset(_ preset: ChatPresetRow) {
        let ids = Set(preset.enabledSkillIDs.compactMap { UUID(uuidString: $0) })
        do {
            _ = try ChatSkillSet.validatedSelection(from: skills, ids: ids)
            if let id = preset.modelID {
                guard profiles.contains(where: { $0.id == id }) else { throw UXError.message("Модель пресета больше не доступна.") }
                select(id)
            }
            mutate(active) { $0.skillIDs = ids; $0.presetInstructions = preset.instructions }
            save()
        } catch { self.error = error.localizedDescription }
    }

    func compare(prompt: String, profileID: UUID) async throws -> String {
        guard let config = profiles.first(where: { $0.id == profileID }),
              let key = try APIKeyStore.load(for: config) else { throw UXError.message("Добавь ключ выбранной модели.") }
        try ProviderClient.validate(config: config)
        let stream = ProviderClient.stream(config: config, apiKey: key,
            messages: [ChatTurn(role: "user", content: String(prompt.prefix(24_000)))])
        var answer = ""
        for try await delta in stream {
            try Task.checkCancellation()
            answer += delta
            if answer.utf8.count >= 96_000 { return String(answer.prefix(24_000)) }
        }
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw UXError.message("Модель не вернула текст.") }
        return answer
    }

    func continueComparison(profileID: UUID, prompt: String, answer: String) {
        guard let profile = profiles.first(where: { $0.id == profileID }) else { return }
        let next = ChatThread(title: String(prompt.prefix(45)), lines: [
            ChatLine(role: "user", text: prompt, originalPrompt: prompt),
            ChatLine(role: "assistant", text: answer, note: profile.model, isModelResponse: true)
        ], modelChoice: .profile(profileID))
        chats.insert(next, at: 0); open(next.id)
    }

    func cancelImport() {
        importTask?.cancel()
        importTask = nil
        importToken = nil
    }

    func appendFiles(_ urls: [URL]) {
        guard importTask == nil else { error = "Дождись завершения текущего импорта."; return }
        let remaining = 5 - files.count
        guard remaining > 0 else { error = "Можно приложить до пяти файлов."; return }
        let token = UUID()
        let chat = active
        importToken = token
        importTask = Task {
            defer { if importToken == token { importToken = nil; importTask = nil } }
            for url in urls.prefix(remaining) {
                do {
                    let item = try await withThrowingTaskGroup(of: TextAttachment.self) { group in
                        group.addTask { try TextAttachment.load(url) }
                        guard let value = try await group.next() else { throw CancellationError() }
                        return value
                    }
                    guard !Task.isCancelled, importToken == token, active == chat, files.count < 5 else { return }
                    files.append(item)
                } catch is CancellationError { return }
                catch { if importToken == token, active == chat { self.error = error.localizedDescription } }
            }
        }
    }

    func send() {
        guard !running, let original = current else { return }
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || !files.isEmpty else { return }
        let config = profile
        guard config != nil || files.isEmpty else { error = "Для отправки вложений подключи провайдера."; return }
        let selectedSkills: [ChatSkill]
        let instructions: String?
        let needsWeb: Bool
        let fallbackKey: String?
        let searchQuery = String(prompt.prefix(256))
        let secret: String
        do {
            selectedSkills = try ChatSkillSet.validatedSelection(from: skills, ids: skillIDs)
            instructions = [
                original.presetInstructions.map { "User-selected preset instructions: " + $0 },
                try ChatSkillSet.makeContext(selectedSkills)
            ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n").nilIfEmpty
            let requiresWeb = try ChatSkillSet.availableTools(in: selectedSkills).contains(.webSearch)
            guard !requiresWeb || web else { throw UXError.message("Выбранному плагину нужен веб-поиск. Включи его для этого чата.") }
            needsWeb = web
            if let config {
                if thinking && !config.supportsReasoning { throw UXError.message("Выбранная модель не поддерживает глубокое мышление.") }
                if needsWeb && !config.supportsWebSearch {
                    guard !searchQuery.isEmpty else { throw UXError.message("Добавь текст поискового запроса. Файлы в Brave Search не отправляются.") }
                    guard let key = try APIKeyStore.load(for: ProviderClient.searchKeyProfile) else {
                        throw UXError.message("Для этой модели нужен ключ Brave Search: Настройки → Веб-поиск.")
                    }
                    fallbackKey = key
                } else { fallbackKey = nil }
                guard !config.model.isEmpty else { throw UXError.message("Выбери или введи ID модели в настройках этого профиля.") }
                try ProviderClient.validate(config: config)
                guard let key = try APIKeyStore.load(for: config) else { throw UXError.message("У выбранного профиля нет API-ключа.") }
                secret = key
            } else {
                guard selectedSkills.isEmpty, !web, !thinking else { throw UXError.message("Выбери сетевую модель для инструментов и скиллов.") }
                fallbackKey = nil
                secret = ""
            }
        } catch { self.error = error.localizedDescription; return }
        cancelImport()
        let copiedFiles = files
        let body = ([String(prompt.prefix(24_000))] + copiedFiles.map {
            "[Вложение: \($0.name), извлечённый фрагмент]\n\($0.text)"
        }).joined(separator: "\n\n")
        let target = active
        let request = UUID()
        let userID = UUID()
        let replyID = UUID()
        let useThinking = thinking
        let previousTurns = Array(original.lines.filter { line in !line.text.isEmpty && (line.role == "user" || (line.role == "assistant" && line.isModelResponse == true) || profiles.contains { $0.model == line.note }) }.suffix(20)).map {
            ChatTurn(role: $0.role, content: String($0.text.prefix(12_000)))
        }
        generation = request
        files = []
        mutate(target) {
            if $0.lines.isEmpty && $0.agentName == nil { $0.title = String((prompt.isEmpty ? copiedFiles.first?.name ?? "Вложения" : prompt).prefix(45)) }
            $0.draft = ""
            $0.lines.append(ChatLine(id: userID, role: "user", text: ([prompt] + copiedFiles.map { "Файл: \($0.name)" }).filter { !$0.isEmpty }.joined(separator: "\n"), note: nil, originalPrompt: prompt))
            $0.lines.append(ChatLine(id: replyID, role: "assistant", text: "", note: config?.model ?? "Демо", isModelResponse: config != nil))
        }
        save()
        worker = Task { [weak self] in
            guard let self else { return }
            do {
                if let config {
                    let turns = previousTurns + [ChatTurn(role: "user", content: body)]
                    var enriched = turns
                    self.updateReply(target, replyID, request) {
                        var logs = selectedSkills.map { "Инструкции в запросе: " + $0.name }
                        if useThinking { logs.append("Включено глубокое мышление") }
                        if needsWeb { logs.append(fallbackKey == nil ? "Запрошен веб-поиск провайдера" : "Запрошен Brave Search") }
                        $0.toolLog = logs
                    }
                    if needsWeb {
                        self.stage = "Поиск источников"
                        if let fallbackKey {
                            let result = try await ProviderClient.grounded(query: searchQuery, apiKey: fallbackKey)
                            try Task.checkCancellation()
                            guard self.generation == request else { throw CancellationError() }
                            enriched.insert(result.context, at: max(0, enriched.count - 1))
                            self.mutate(target) { thread in
                                if let i = thread.lines.firstIndex(where: { $0.id == replyID }) {
                                    thread.lines[i].links = result.sources.map { ChatLink(title: $0.title, url: $0.url) }
                                    thread.lines[i].toolLog = (thread.lines[i].toolLog ?? []) + ["Brave Search: \(result.sources.count) источников"]
                                }
                            }
                        }
                    } else if useThinking {
                        self.stage = "Глубокое мышление"
                    }
                    let stream = ProviderClient.events(config: config, apiKey: secret, messages: enriched,
                        reasoning: useThinking, webSearch: needsWeb && fallbackKey == nil, systemInstructions: instructions)
                    var staged = ""
                    var last = ContinuousClock.now
                    do {
                        for try await event in stream {
                            try Task.checkCancellation()
                            switch event {
                            case .text(let delta):
                                staged += delta
                            case .sources(let results):
                                self.updateReply(target, replyID, request) {
                                    $0.links = results.map { ChatLink(title: $0.title, url: $0.url) }
                                    $0.toolLog = ($0.toolLog ?? []) + ["Веб-поиск провайдера: \(results.count) источников"]
                                }
                            case .usage(let input, let output):
                                let cost = config.inputPricePerMillion.flatMap { inputRate in
                                    config.outputPricePerMillion.map { outputRate in
                                        (Double(input) * inputRate + Double(output) * outputRate) / 1_000_000
                                    }
                                }
                                self.updateReply(target, replyID, request) { $0.usage = ChatUsage(input: input, output: output, estimatedUSD: cost) }
                            }
                            if ContinuousClock.now - last >= .milliseconds(48) {
                                self.patchReply(target, replyID, request, staged)
                                staged = ""; last = .now
                            }
                        }
                    } catch {
                        self.patchReply(target, replyID, request, staged)
                        throw error
                    }
                    self.patchReply(target, replyID, request, staged)
                } else {
                    let lines = ["Это локальное демо ChatAi. ", "Твой ввод не отправлялся в интернет.\n\n", "Подключи провайдера, чтобы получить настоящий ответ со стримингом."]
                    for line in lines {
                        try await Task.sleep(for: .milliseconds(220))
                        self.patchReply(target, replyID, request, line)
                    }
                }
                self.finish(target, replyID, request, failure: nil)
            } catch is CancellationError {
                self.finish(target, replyID, request, failure: "Остановлено")
            } catch {
                self.finish(target, replyID, request, failure: error.localizedDescription)
            }
        }
    }

    func stop() {
        guard let token = generation else { return }
        worker?.cancel()
        if let reply = current?.lines.last, reply.role == "assistant" { finish(active, reply.id, token, failure: "Остановлено") }
        else { generation = nil; stage = nil; worker = nil; save() }
    }

    private func updateReply(_ chat: UUID, _ line: UUID, _ token: UUID, _ change: (inout ChatLine) -> Void) {
        guard generation == token else { return }
        mutate(chat) { if let i = $0.lines.firstIndex(where: { $0.id == line }) { change(&$0.lines[i]) } }
    }
    private func patchReply(_ chat: UUID, _ line: UUID, _ token: UUID, _ delta: String) {
        guard generation == token, !delta.isEmpty else { return }
        mutate(chat) { if let i = $0.lines.firstIndex(where: { $0.id == line }) { $0.lines[i].text += delta } }
    }
    private func finish(_ chat: UUID, _ line: UUID, _ token: UUID, failure: String?) {
        guard generation == token else { return }
        if let failure {
            mutate(chat) {
                if let i = $0.lines.firstIndex(where: { $0.id == line }) {
                    $0.lines[i].note = failure
                    $0.lines[i].isModelResponse = false
                    if $0.lines[i].text.isEmpty { $0.lines[i].text = failure }
                    if $0.lines[i].toolLog?.isEmpty == false {
                        $0.lines[i].toolLog?.append("Запрос не завершён: " + failure)
                    }
                }
            }
        }
        generation = nil; worker = nil; stage = nil
        save()
    }
    private func mutate(_ id: UUID, _ mutation: (inout ChatThread) -> Void) {
        if let i = chats.firstIndex(where: { $0.id == id }) { mutation(&chats[i]) }
    }
    func save(immediate: Bool = false) {
        guard !historyReadFailed else { return }
        saveTask?.cancel()
        let snapshot = ChatSnapshot(chats: chats, profiles: profiles, active: active, selected: defaultProfileID, skills: skills, presets: presets)
        saveTask = Task {
            if !immediate { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            do { try await disk.write(snapshot) } catch { if !Task.isCancelled { self.error = "Не удалось сохранить историю." } }
        }
    }
}

struct ChatSnapshot: Codable, Sendable {
    var chats: [ChatThread]
    var profiles: [ProviderConfig]
    var active: UUID
    var selected: UUID?
    var skills: [ChatSkill]?
    var presets: [ChatPresetRow]?
}

actor DiskStore {
    private static func path() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = base.appendingPathComponent("ChatAi", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder.appendingPathComponent("history-v1.json")
    }
    nonisolated static func read() throws -> ChatSnapshot? {
        let url = try path()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ChatSnapshot.self, from: Data(contentsOf: url))
    }
    func write(_ snapshot: ChatSnapshot) throws {
        try Task.checkCancellation()
        let url = try Self.path()
        try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
    }
}


private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
