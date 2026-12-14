import SwiftUI
import ChatCore

@MainActor
struct NetworkModelPicker: View {
    let profiles: [ProviderConfig]
    let onPick: (ProviderConfig, String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var providers: [ProviderConfig] {
        var identities: Set<String> = []
        return profiles.filter { identities.insert($0.kind.rawValue + "|" + $0.baseURL).inserted }
    }
    var body: some View {
        NavigationStack {
            List {
                if providers.isEmpty {
                    Text("Добавь провайдера в настройках.").foregroundStyle(.secondary)
                }
                ForEach(providers) { profile in
                    NavigationLink(profile.name) { ProviderModelsList(profile: profile, onPick: onPick) }
                }
            }
            .navigationTitle("Модели провайдеров")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
}

@MainActor
private struct ProviderModelsList: View {
    let profile: ProviderConfig
    let onPick: (ProviderConfig, String) -> Void
    @State private var found: [String] = []
    @State private var query = ""
    @State private var status = "Загружаю список моделей…"
    var body: some View {
        List {
            if found.isEmpty {
                Text(status).foregroundStyle(.secondary)
            }
            let filtered = found.filter { query.isEmpty || $0.localizedStandardContains(query) }
            ForEach(filtered, id: \.self) { id in
                Button { onPick(profile, id) } label: { Text(verbatim: id) }
            }
            if !found.isEmpty && filtered.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary) }
        }
        .searchable(text: $query, prompt: "ID модели")
        .navigationTitle(profile.name)
        .task {
            do {
                guard let key = try APIKeyStore.load(for: profile) else {
                    status = "В профиле нет API-ключа."
                    return
                }
                let ids = try await ProviderClient.models(config: profile, apiKey: key)
                try Task.checkCancellation()
                found = Array(Set(ids)).sorted()
                status = "Провайдер не вернул список моделей. ID можно ввести в настройках."
            } catch is CancellationError {
            } catch { status = error.localizedDescription }
        }
    }
}
