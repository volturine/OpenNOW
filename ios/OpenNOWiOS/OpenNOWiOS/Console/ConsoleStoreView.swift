import SwiftUI

// MARK: - Model

/// The console Store's state, kept by the shell: the catalog in title order (worked out once per
/// catalog revision), the poster the info panel describes, and the grid's moves.
@MainActor
final class ConsoleStoreModel: ObservableObject {
    static let posterPrefix = "store.game."
    static let retryFocusID = "store.retry"

    static func posterID(_ game: CloudGame) -> String { posterPrefix + game.id }

    /// The game the info panel and the backdrop describe, by id: the poster last focused.
    @Published private(set) var selectedID: String?
    let grid = ConsolePosterGridModel()

    private var cachedRevision: UUID?
    private var cachedGames: [CloudGame] = []

    /// The whole catalog in title order, as the console Store has no search or filters
    /// (`StoreScreen.qml`). Touch Store's search is its own and does not narrow this.
    func games(store: OpenNOWStore) -> [CloudGame] {
        if cachedRevision != store.catalogRevision {
            cachedRevision = store.catalogRevision
            cachedGames = CatalogSortMode.title.sorted(store.catalogGames)
        }
        return cachedGames
    }

    func posterIDs(store: OpenNOWStore) -> [String] {
        games(store: store).map { Self.posterPrefix + $0.id }
    }

    func selectedGame(store: OpenNOWStore) -> CloudGame? {
        let games = games(store: store)
        return games.first { $0.id == selectedID } ?? games.first
    }

    func noteFocus(_ id: String?) {
        guard let id, id.hasPrefix(Self.posterPrefix) else { return }
        selectedID = String(id.dropFirst(Self.posterPrefix.count))
    }

    /// Store's hints (`StoreScreen.qml:316-318`): A Details on a game, A Try again when the
    /// catalog failed to load, nothing while it loads.
    func hintState(store: OpenNOWStore) -> ConsoleGridHintState {
        if selectedGame(store: store) != nil { return .game(pinned: false) }
        return store.catalogError != nil && !store.isLoadingGames ? .error : .none
    }
}

// MARK: - Page

/// Console Store (§5.6, `StoreScreen.qml`): the GEFORCE NOW CATALOG overline, "Available games"
/// and the count, the poster grid with each game's store marks, and a bottom info panel for the
/// focused game (title, publisher and genre, AVAILABLE ON, owned line). A opens details, B goes
/// back to Home. The catalog keeps loading underneath; the count says so while it does.
struct ConsoleStoreView: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var model: ConsoleStoreModel
    let onOpenDetails: (CloudGame) -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let games = model.games(store: store)
        VStack(alignment: .leading, spacing: metrics.isPad ? 10 : 4) {
            header(count: games.count)
            if games.isEmpty {
                notice
            } else {
                ConsolePosterGrid(games: games, navigator: navigator, grid: model.grid) { game in
                    poster(game)
                } footer: {
                    if store.isLoadingFullCatalog {
                        Text("Loading more games…")
                            .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .semiBold, relativeTo: .subheadline))
                            .foregroundStyle(theme.textMuted)
                            .frame(maxWidth: .infinity, minHeight: metrics.isPad ? 67 : 44)
                    }
                }
                if let game = model.selectedGame(store: store) {
                    infoPanel(game)
                }
            }
        }
        .onChangeCompat(of: navigator.focusedID) { id in
            if navigator.region == .page { model.noteFocus(id) }
        }
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                if metrics.isPad {
                    Text("GEFORCE NOW CATALOG")
                        .openNowOverline(12)
                        .foregroundStyle(theme.textMuted)
                }
                Text("Available games")
                    .font(OpenNOWFont.nunito(metrics.isPad ? 28 : 20, .black, relativeTo: .title))
                    .tracking(metrics.isPad ? -0.56 : -0.4)
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            if count > 0 {
                Text(countLabel(count))
                    .font(OpenNOWFont.mono(metrics.isPad ? 12 : 11, relativeTo: .caption))
                    .tracking(1.2)
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, (19 * metrics.scale).rounded())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// "N GAMES", with "LOADING MORE" while the rest of the catalog arrives
    /// (`StoreScreen.qml` "Loaded N of M games"; iOS learns the total only at the end).
    private func countLabel(_ count: Int) -> String {
        let games = count == 1 ? "1 game" : "\(count) games"
        return (store.isLoadingFullCatalog ? "\(games) · loading more" : games).uppercased()
    }

    // MARK: Grid

    private func poster(_ game: CloudGame) -> some View {
        let id = ConsoleStoreModel.posterID(game)
        return OpenNOWConsolePoster(game: game, stores: OpenNOWConsoleStores.stores(for: game),
                                    isPinned: false, focus: navigator.focus(of: id)) {
            navigator.requestFocus(id)
            onOpenDetails(game)
        }
        .consoleFocusable(id: id, onActivate: { onOpenDetails(game) })
    }

    /// Loading or a catalog that failed (`StoreScreen.qml:184-213`), with Try again as a focus stop.
    @ViewBuilder
    private var notice: some View {
        let failed = store.catalogError != nil && !store.isLoadingGames
        VStack(spacing: 10) {
            if !failed {
                ProgressView().tint(theme.textMuted)
            }
            Text(failed ? "Catalog unavailable" : "Loading the live catalog…")
                .font(OpenNOWFont.nunito(metrics.isPad ? 21 : 17, .black, relativeTo: .title3))
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            if failed, let error = store.catalogError {
                Text(error)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .semiBold, relativeTo: .subheadline))
                    .foregroundStyle(theme.textMuted)
                let id = ConsoleStoreModel.retryFocusID
                Button("Try again", action: retry)
                    .buttonStyle(.openNowPrimary)
                    .disabled(store.isLoadingGames || store.isLoadingFullCatalog)
                    .openNowFocusFrame(radius: 26, focus: navigator.focus(of: id), showsIdleBorder: false)
                    .consoleFocusable(id: id, onActivate: retry)
                    .fixedSize()
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 560)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func retry() {
        guard !store.isLoadingGames, !store.isLoadingFullCatalog else { return }
        Task { await store.refreshCatalog() }
    }

    // MARK: Info panel

    /// The focused game along the bottom (`StoreScreen.qml:216-310`): title and publisher line on
    /// the left; AVAILABLE ON with up to four store marks and the owned line on the right. Facts
    /// that do not fit give way, the store label first.
    private func infoPanel(_ game: CloudGame) -> some View {
        let stores = Array(OpenNOWConsoleStores.stores(for: game).prefix(4))
        let owned = OpenNOWConsoleStores.ownedStore(game)
        return HStack(spacing: metrics.isPad ? 20 : 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(game.title)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 18 : 14, .black, relativeTo: .headline))
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                if let line = OpenNOWConsoleStores.publisherLine(game) {
                    Text(line)
                        .font(OpenNOWFont.nunito(metrics.isPad ? 12 : 11, .bold, relativeTo: .footnote))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                facts(stores: stores, owned: owned, labelled: true)
                facts(stores: stores, owned: owned, labelled: false)
                facts(stores: [], owned: owned, labelled: false)
            }
        }
        .padding(.horizontal, metrics.isPad ? 20 : 14)
        .frame(minHeight: metrics.isPad ? 67 : 44)
        .openNowGlass(radius: metrics.isPad ? 22 : 16, strong: true)
        .padding(.horizontal, (19 * metrics.scale).rounded())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
    }

    private func facts(stores: [String], owned: String?, labelled: Bool) -> some View {
        HStack(spacing: metrics.isPad ? 15 : 10) {
            if !stores.isEmpty {
                if labelled {
                    Text("AVAILABLE ON")
                        .openNowOverline(11)
                        .foregroundStyle(theme.textMuted)
                }
                HStack(spacing: 6) {
                    ForEach(stores, id: \.self) { OpenNOWStoreDisc(store: $0, size: metrics.isPad ? 22 : 18) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Available on " + stores.map(storeDisplayName).joined(separator: ", "))
            }
            if let owned {
                if !stores.isEmpty {
                    theme.seam.frame(width: 1, height: metrics.isPad ? 31 : 22)
                }
                HStack(spacing: 6) {
                    Circle().fill(theme.mint).frame(width: 7, height: 7)
                    Text("In your \(owned) library")
                        .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .extraBold, relativeTo: .footnote))
                        .foregroundStyle(colorScheme == .light ? theme.successText : theme.mint)
                        .lineLimit(1)
                }
            }
        }
        .fixedSize()
    }
}
