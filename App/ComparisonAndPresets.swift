import Foundation
import SwiftUI

@MainActor
struct ChatComparisonSheet: View {
    let models: [ChatModelOption]
    let service: @MainActor (String, UUID) async throws -> String
    let onContinue: (UUID, String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: String
    @State private var first: UUID?
    @State private var second: UUID?
    @State private var pending: Run?
    @State private var current: Run?
    @State private var firstResult: Panel = .working
    @State private var secondResult: Panel = .working
    @State private var firstTask: Task<Void, Never>?
    @State private var secondTask: Task<Void, Never>?

    private struct Run: Identifiable {
        let id = UUID()
        let prompt: String
        let first: ChatModelOption
        let second: ChatModelOption
    }
    private enum Panel {
        case working, success(String), failed(String)

        var running: Bool {
            if case .working = self { return true }
            return false
        }
    }

    init(
        models: [ChatModelOption],
        initialPrompt: String = "",
        initialProfileID: UUID? = nil,
        service: @escaping @MainActor (String, UUID) async throws -> String,
        onContinue: @escaping (UUID, String, String) -> Void
    ) {
        self.models = models
        self.service = service
        self.onContinue = onContinue
        let primary = models.first { $0.id == initialProfileID }?.id ?? models.first?.id
        _first = State(initialValue: primary)
        _second = State(initialValue: models.first { $0.id != primary }?.id)
        _prompt = State(initialValue: String(initialPrompt.prefix(24_000)))
    }

    private var working: Bool { current != nil && (firstResult.running || secondResult.running) }
    private var candidate: Run? {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, first != second,
              let a = models.first(where: { $0.id == first }),
              let b = models.first(where: { $0.id == second }) else { return nil }
        return Run(prompt: prompt, first: a, second: b)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    picker("Первая модель", selection: $first, excluding: second)
                    picker("Вторая модель", selection: $second, excluding: first)
                } footer: {
                    Text(models.count < 2
                         ? "Для сравнения нужны два разных настроенных профиля."
                         : "Обе модели получат одинаковый запрос. История текущего чата и его файлы не передаются.")
                }
                .disabled(working)
                Section("Запрос") {
                    TextField("Что спросить у обеих моделей?", text: Binding(
                        get: { prompt }, set: { prompt = String($0.prefix(24_000)) }
                    ), axis: .vertical)
                    .lineLimit(3...8)
                    .disabled(working)
                    .accessibilityIdentifier("compare.prompt")
                }
                Section {
                    if working {
                        Button("Остановить сравнение", role: .cancel) { cancel() }
                    } else {
                        Button("Сравнить · 2 сетевых запроса") { pending = candidate }
                            .disabled(candidate == nil)
                            .accessibilityIdentifier("compare.start")
                    }
                }
                if let current {
                    result(firstResult, profile: current.first, run: current)
                    result(secondResult, profile: current.second, run: current)
                }
            }
            .navigationTitle("Сравнить модели")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { cancel(); dismiss() }
                }
            }
        }
        .tint(Orbit.accent)
        .confirmationDialog("Отправить два запроса?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { run in
            Button("Отправить обеим моделям") { pending = nil; start(run) }
            Button("Отмена", role: .cancel) { pending = nil }
        } message: { run in
            Text("Промпт получат «\(run.first.title)» и «\(run.second.title)». Каждый провайдер может списать средства за свой запрос.")
        }
        .onDisappear { cancel() }
    }

    private func picker(_ label: String, selection: Binding<UUID?>, excluding other: UUID?) -> some View {
        Picker(label, selection: selection) {
            Text("Не выбрана").tag(nil as UUID?)
            ForEach(models.filter { $0.id != other || $0.id == selection.wrappedValue }) { choice in
                Text(verbatim: choice.detail.isEmpty ? choice.title : "\(choice.title) · \(choice.detail)")
                    .tag(Optional(choice.id))
            }
        }
    }

    private func result(_ panel: Panel, profile: ChatModelOption, run: Run) -> some View {
        Section {
            switch panel {
            case .working:
                ProgressView("Ожидание ответа…")
            case .failed(let details):
                Label(details, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Orbit.secondary)
            case .success(let answer):
                Text(verbatim: answer).textSelection(.enabled)
                Button("Продолжить с этой моделью", systemImage: "arrow.turn.down.right") {
                    cancel()
                    dismiss()
                    onContinue(profile.id, run.prompt, answer)
                }
                .disabled(!models.contains { $0.id == profile.id })
            }
        } header: {
            Text(verbatim: profile.detail.isEmpty ? profile.title : "\(profile.title) · \(profile.detail)")
        }
    }

    private func start(_ run: Run) {
        cancel()
        current = run
        firstResult = .working
        secondResult = .working
        firstTask = launch(run, profileID: run.first.id, firstSlot: true)
        secondTask = launch(run, profileID: run.second.id, firstSlot: false)
    }

    private func launch(_ run: Run, profileID: UUID, firstSlot: Bool) -> Task<Void, Never> {
        Task { @MainActor in
            let next: Panel
            do {
                let answer = try await service(run.prompt, profileID)
                next = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? .failed("Провайдер вернул пустой ответ.") : .success(answer)
            } catch is CancellationError {
                next = .failed("Запрос остановлен.")
            } catch {
                next = .failed("Не удалось получить ответ от этой модели.")
            }
            guard !Task.isCancelled, current?.id == run.id else { return }
            if firstSlot { firstResult = next } else { secondResult = next }
        }
    }

    private func cancel() {
        firstTask?.cancel()
        secondTask?.cancel()
        firstTask = nil
        secondTask = nil
        if firstResult.running { firstResult = .failed("Запрос остановлен.") }
        if secondResult.running { secondResult = .failed("Запрос остановлен.") }
    }
}

struct ChatPresetRow: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var name: String
    var modelID: UUID?
    var enabledSkillIDs: Set<String>
    var instructions: String
}

struct ChatPresetSkillOption: Identifiable {
    let id: String
    let title: String
}

@MainActor
struct ChatPresetsSheet: View {
    let presets: [ChatPresetRow]
    let models: [ChatModelOption]
    let skills: [ChatPresetSkillOption]
    let onApply: (ChatPresetRow) -> Void
    let onSave: (ChatPresetRow) -> Void
    let onDelete: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ChatPresetRow?
    @State private var deleting: ChatPresetRow?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Создать пресет", systemImage: "plus.circle") {
                        editing = ChatPresetRow(id: UUID(), name: "", modelID: nil, enabledSkillIDs: [], instructions: "")
                    }
                } footer: {
                    Text("Пресет хранит модель, навыки и инструкции для чата. Сам по себе он не отправляет запросы.")
                }
                Section("Твои пресеты") {
                    if presets.isEmpty {
                        Text("Сохранённых пресетов пока нет.").foregroundStyle(Orbit.secondary)
                    }
                    ForEach(presets) { preset in
                        Button {
                            dismiss()
                            onApply(preset)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: preset.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Orbit.ink)
                                Text("Навыков: \(preset.enabledSkillIDs.count)")
                                    .font(.caption).foregroundStyle(Orbit.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint(
                            Text("Применить настройки к текущему чату.")
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Удалить", systemImage: "trash", role: .destructive) { deleting = preset }
                            Button("Изменить", systemImage: "pencil") { editing = preset }
                        }
                        .contextMenu {
                            Button("Изменить", systemImage: "pencil") { editing = preset }
                            Button("Удалить", systemImage: "trash", role: .destructive) { deleting = preset }
                        }
                    }
                }
            }
            .navigationTitle("Пресеты")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .tint(Orbit.accent)
        .sheet(item: $editing) { value in
            ChatPresetEditor(preset: value, models: models, skills: skills) { saved in
                onSave(saved)
                editing = nil
            }
        }
        .confirmationDialog("Удалить пресет?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { preset in
            Button("Удалить", role: .destructive) { onDelete(preset.id); deleting = nil }
            Button("Отмена", role: .cancel) { deleting = nil }
        } message: { preset in
            Text("«\(preset.name)» будет удалён. Сообщения в чатах останутся.")
        }
    }
}

@MainActor
private struct ChatPresetEditor: View {
    @State var preset: ChatPresetRow
    let models: [ChatModelOption]
    let skills: [ChatPresetSkillOption]
    let onSave: (ChatPresetRow) -> Void
    @Environment(\.dismiss) private var dismiss

    private var name: String { String(preset.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
    private var selectedModelMissing: Bool {
        guard let id = preset.modelID else { return false }
        return !models.contains { $0.id == id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Название") {
                    TextField("Например, Редактор", text: $preset.name)
                }
                Section("Модель") {
                    Picker("Профиль модели", selection: $preset.modelID) {
                        Text("Не менять модель чата").tag(nil as UUID?)
                        if selectedModelMissing {
                            Text("Удалённый профиль").tag(preset.modelID)
                        }
                        ForEach(models) { option in
                            Text(verbatim: option.detail.isEmpty ? option.title : "\(option.title) · \(option.detail)")
                                .tag(Optional(option.id))
                        }
                    }
                }
                Section("Активные навыки") {
                    if skills.isEmpty { Text("Нет доступных навыков.").foregroundStyle(Orbit.secondary) }
                    ForEach(skills) { skill in
                        Toggle(skill.title, isOn: Binding(
                            get: { preset.enabledSkillIDs.contains(skill.id) },
                            set: { enabled in
                                if enabled { preset.enabledSkillIDs.insert(skill.id) }
                                else { preset.enabledSkillIDs.remove(skill.id) }
                            }
                        ))
                    }
                }
                Section("Инструкции · необязательно") {
                    TextField("Как должен отвечать ИИ?", text: Binding(
                        get: { preset.instructions }, set: { preset.instructions = String($0.prefix(8_000)) }
                    ), axis: .vertical)
                    .lineLimit(3...9)
                }
            }
            .navigationTitle("Пресет")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard !name.isEmpty else { return }
                        var result = preset
                        result.name = name
                        if selectedModelMissing { result.modelID = nil }
                        result.enabledSkillIDs.formIntersection(Set(skills.map(\.id)))
                        result.instructions = result.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(result)
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
        .tint(Orbit.accent)
    }
}
