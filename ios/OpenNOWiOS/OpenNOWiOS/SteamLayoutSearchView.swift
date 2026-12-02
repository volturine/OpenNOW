#if os(iOS)
import SwiftUI

/// Searches Steam for community layouts for a game and imports the one the player picks.
struct SteamLayoutSearchView: View {
    /// Called with each layout once it has been imported.
    let onImport: (SteamLayoutLibrary.Entry) -> Void
    @ObservedObject private var library = SteamLayoutLibrary.shared
    @State private var key = SteamLayoutSearch.apiKey
    @State private var game: String
    @State private var words = ""
    @State private var controllerType = ""
    @State private var results: [SteamLayoutSearchResult] = []
    @State private var searching = false
    @State private var searched = false
    @State private var importingID: String?
    @State private var message: String?
    @Environment(\.openNowTheme) private var theme

    init(gameTitle: String?, onImport: @escaping (SteamLayoutLibrary.Entry) -> Void) {
        self.onImport = onImport
        _game = State(initialValue: gameTitle ?? "")
    }

    var body: some View {
        OpenNOWForm {
            Section {
                SecureField("Steam Web API Key", text: $key,
                            prompt: Text("Steam Web API Key").foregroundColor(theme.textMuted))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: key) { SteamLayoutSearch.apiKey = $0 }
                Link("Get a Free Key from Steam", destination: URL(string: "https://steamcommunity.com/dev/apikey")!)
            } footer: {
                OpenNOWFormFooter("Steam only answers searches that carry a Web API key. Any Steam account can create one: sign in, enter any domain name such as localhost, and copy the key here. It is kept in this device's keychain and sent only to Steam. Importing by link or ID does not need it.")
            }

            Section {
                TextField("Game", text: $game, prompt: Text("Game").foregroundColor(theme.textMuted))
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(search)
                TextField("Words in the Layout's Name (Optional)", text: $words,
                          prompt: Text("Words in the Layout's Name (Optional)").foregroundColor(theme.textMuted))
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(search)
                OpenNOWSettingsPicker(String(localized: "Made For"), selection: $controllerType,
                                      options: [OpenNOWOption(value: "", label: String(localized: "Any Controller")),
                                                OpenNOWOption(value: "controller_triton", label: String(localized: "Steam Controller")),
                                                OpenNOWOption(value: "controller_neptune", label: String(localized: "Steam Deck"))],
                                      presentation: .segmented)
                Button(searching ? "Searching…" : "Search") { search() }
                    .disabled(searching || key.isEmpty || game.trimmingCharacters(in: .whitespaces).isEmpty)
                if let message {
                    Text(message)
                        .font(.openNow.caption)
                        .foregroundStyle(theme.textMuted)
                }
            } footer: {
                OpenNOWFormFooter("Use the game's name as Steam shows it. Games that are not on Steam, such as World of Warcraft, are found by the name players gave their shortcut, so try the plain name.")
            }

            if !results.isEmpty {
                Section {
                    ForEach(results) { result in row(result) }
                } header: {
                    OpenNOWSectionHeader("Layouts")
                }
            } else if searched, !searching, message == nil {
                Section {
                    OpenNOWEmptyState(String(localized: "No layouts found"), systemImage: "magnifyingglass",
                                      message: String(localized: "No public layouts were found for that game."))
                        .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("Find Layouts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ result: SteamLayoutSearchResult) -> some View {
        let imported = library.entries.contains { $0.workshopID == result.id }
        var details = [result.controllerName]
        if result.subscriptions > 0 { details.append(String(localized: "\(result.subscriptions) users")) }
        if !result.features.isEmpty { details.append(result.features.joined(separator: ", ")) }
        return Button {
            importLayout(result)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(result.title.isEmpty ? result.id : result.title)
                        .font(.openNow.rowTitle)
                        .foregroundStyle(theme.label)
                    Spacer(minLength: 8)
                    if importingID == result.id {
                        ProgressView()
                    } else if imported {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(theme.successText)
                            .accessibilityLabel("Imported")
                    }
                }
                Text(details.joined(separator: " · "))
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
                if result.usesNativeActions {
                    Text("Built on the game's own Steam Input actions; back buttons, menus and trackpad bindings may do nothing here.")
                        .font(.openNow.caption)
                        .foregroundStyle(theme.warningText)
                }
                if !result.summary.isEmpty {
                    Text(result.summary)
                        .font(.openNow.caption)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(3)
                }
            }
        }
        .disabled(importingID != nil)
    }

    private func search() {
        guard !searching, !key.isEmpty, !game.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true
        message = nil
        Task { @MainActor in
            defer {
                searching = false
                searched = true
            }
            do {
                results = try await SteamLayoutSearch.search(
                    game: game, text: words, controllerType: controllerType.isEmpty ? nil : controllerType, key: key)
            } catch {
                results = []
                message = error.localizedDescription
            }
        }
    }

    private func importLayout(_ result: SteamLayoutSearchResult) {
        guard importingID == nil else { return }
        importingID = result.id
        message = nil
        Task { @MainActor in
            defer { importingID = nil }
            do {
                let entry = try await library.importFromSteam(result.id)
                onImport(entry)
                message = String(localized: "Imported \(entry.title). It is now the layout in use.")
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
#endif
