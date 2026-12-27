import Combine
import SwiftUI

// MARK: - Poster grid

/// D-pad moves through a console poster grid by index, as desktop's Library and Store grids do
/// (`LibraryScreen.qml` GridView, `StoreScreen.qml` `moveSelection`): left and right stay in the
/// row, up and down step a whole row, and down onto a shorter last row lands on its last poster.
/// Moving by index rather than by what is on screen lets focus reach rows the lazy grid has not
/// built yet: the grid scrolls the poster in, and focus lands once it is laid out.
@MainActor
final class ConsolePosterGridModel: ObservableObject {
    /// A poster the grid should scroll to; the serial makes a repeat of the same id a new request.
    struct ScrollRequest: Equatable {
        let id: String
        let serial: Int
    }

    /// The columns the grid last laid out.
    var columns = 1
    @Published private(set) var scrollRequest: ScrollRequest?

    /// The index a press goes to from `index`, or nil when it leaves the grid: up from the first
    /// row, down from the last, left or right past the row's ends.
    nonisolated static func target(from index: Int, count: Int, columns: Int, _ direction: ConsoleDirection) -> Int? {
        guard count > 0, (0..<count).contains(index) else { return nil }
        let columns = max(1, columns)
        switch direction {
        case .left:
            return index % columns == 0 ? nil : index - 1
        case .right:
            return index % columns == columns - 1 || index + 1 >= count ? nil : index + 1
        case .up:
            return index >= columns ? index - columns : nil
        case .down:
            if index + columns < count { return index + columns }
            return index / columns < (count - 1) / columns ? count - 1 : nil
        }
    }

    /// Moves focus within the grid whose posters have the focus ids `ids`, in order. Returns false
    /// when focus is not on a poster, or the press leaves the grid upwards or downwards, so the
    /// navigator's spatial move takes over (the search row above, the nav pill below). Left and
    /// right at a row's ends stay put, as desktop's grid does.
    func move(_ direction: ConsoleDirection, ids: [String], navigator: ConsoleFocusNavigator) -> Bool {
        guard navigator.region == .page, let focused = navigator.focusedID,
              let index = ids.firstIndex(of: focused) else { return false }
        guard let target = Self.target(from: index, count: ids.count, columns: columns, direction) else {
            return direction == .left || direction == .right
        }
        let id = ids[target]
        navigator.requestFocus(id)
        if navigator.focusedID != id {
            // Not built yet: scroll it in, and the request lands once it is laid out.
            scrollRequest = ScrollRequest(id: id, serial: (scrollRequest?.serial ?? 0) + 1)
        }
        return true
    }
}

/// A console poster grid: as many fixed columns at the console poster pitch as fit, built
/// lazily, scrolled to follow focus. Each poster registers itself as a focusable.
struct ConsolePosterGrid<Poster: View, Footer: View>: View {
    let games: [CloudGame]
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var grid: ConsolePosterGridModel
    @ViewBuilder let poster: (CloudGame) -> Poster
    @ViewBuilder let footer: () -> Footer

    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How many poster columns fit across `width`.
    static func columns(fitting width: CGFloat, metrics: ConsoleMetrics) -> Int {
        let gap = metrics.posterPitch - metrics.posterWidth
        return max(1, Int((width + gap) / metrics.posterPitch))
    }

    var body: some View {
        // Room for the focused poster's 1.04 scale and 5 pt halo inside the scroll view.
        let padding = (19 * metrics.scale).rounded()
        let gap = metrics.posterPitch - metrics.posterWidth
        GeometryReader { proxy in
            let columns = Self.columns(fitting: proxy.size.width - padding * 2, metrics: metrics)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(metrics.posterWidth), spacing: gap),
                                                 count: columns),
                                  alignment: .leading,
                                  spacing: metrics.posterRowPitch - metrics.posterHeight) {
                            ForEach(games) { game in
                                poster(game)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Games")
                        footer()
                    }
                    .padding(padding)
                }
                .scrollIndicators(.hidden)
                .consoleScrollFollowsFocus(navigator, region: .page, scroller: scroller)
                .onChangeCompat(of: grid.scrollRequest) { request in
                    guard let request else { return }
                    withAnimation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion)) {
                        scroller.scrollTo(request.id)
                    }
                }
            }
            .onAppear { grid.columns = columns }
            .onChangeCompat(of: columns) { grid.columns = $0 }
        }
    }
}

/// What the console Library and Store hints describe (§5.5): a game, nothing to act on, a catalog
/// that failed to load, or Library's search field taking text.
enum ConsoleGridHintState: Equatable {
    case game(pinned: Bool)
    case none
    case error
    case searching
}

// MARK: - Library model

/// The console Library's state, kept by the shell so the search, the filters and the place in the
/// grid survive switching pages: the criteria, the games they select, the Filter & sort sheet and
/// its level, whether the search field is taking text, and the poster the side panel describes.
@MainActor
final class ConsoleLibraryModel: ObservableObject {
    /// The Filter & sort sheet's sections (`LibraryScreen.qml:84-106`). "Show" offers the pinned
    /// set, which is what iOS calls Favourites; desktop's GeForce NOW account favourites are not
    /// something the iOS app has.
    enum FilterSection: String, CaseIterable, Identifiable {
        case sort
        case store
        case genre
        case show

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sort: return "Sort"
            case .store: return "Store"
            case .genre: return "Genre"
            case .show: return "Show"
            }
        }

        var focusID: String { "library.filter.section.\(rawValue)" }
    }

    struct FilterOption: Identifiable, Equatable {
        let id: String
        let label: String
    }

    static let searchFocusID = "library.search"
    static let filterFocusID = "library.filter"
    static let retryFocusID = "library.retry"
    static let sheetBackFocusID = "library.filter.back"
    static let sheetResetFocusID = "library.filter.reset"
    static let allOptionID = "__all"
    static let posterPrefix = "library.game."

    static func posterID(_ game: CloudGame) -> String { posterPrefix + game.id }

    static func optionFocusID(_ section: FilterSection, _ option: String) -> String {
        "library.filter.option.\(section.rawValue).\(option)"
    }

    @Published var criteria = LibraryScreenCriteria()
    @Published private(set) var isFilterOpen = false
    /// The section whose options the sheet lists, or nil for the list of sections.
    @Published private(set) var filterSection: FilterSection?
    @Published private(set) var isSearching = false
    /// The game the side panel and the hints describe, by id: the poster last focused.
    @Published private(set) var selectedID: String?

    let presentation = LibraryPresentationModel()
    let grid = ConsolePosterGridModel()
    private var forwarding: AnyCancellable?

    init() {
        // The shell reads the games through this model (hints, backdrop), so it hears their changes.
        forwarding = presentation.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var games: [CloudGame] { presentation.items.map(\.game) }

    var posterIDs: [String] { presentation.items.map { Self.posterPrefix + $0.id } }

    /// The game the panel describes: the last focused poster while it is still shown, else the
    /// first, as desktop's grid starts at its first item.
    var selectedGame: CloudGame? {
        let items = presentation.items
        return items.first { $0.id == selectedID }?.game ?? items.first?.game
    }

    func update(store: OpenNOWStore) {
        presentation.update(games: store.visibleLibraryGames, sourceRevision: store.catalogRevision,
                            accountID: store.user?.userId, favoriteIDs: store.settings.favoriteGameIds,
                            criteria: criteria)
    }

    /// Focus moved; a poster becomes the one the panel describes.
    func noteFocus(_ id: String?) {
        guard let id, id.hasPrefix(Self.posterPrefix) else { return }
        selectedID = String(id.dropFirst(Self.posterPrefix.count))
    }

    /// Y is about to take `game` off Home. While Show is Favourites its poster then leaves the grid,
    /// so focus goes first to the poster that moves into its place (the last one when it was last),
    /// as desktop keeps its grid focused and clamps `currentIndex`.
    func focusPastUnpinned(_ game: CloudGame, store: OpenNOWStore, navigator: ConsoleFocusNavigator) {
        let id = Self.posterID(game)
        guard criteria.favoritesOnly, store.isFavorite(game), navigator.region == .page,
              navigator.focusedID == id, let next = Self.neighbour(of: id, in: posterIDs) else { return }
        navigator.requestFocus(next)
    }

    /// The poster after `id`, or before it when it is the last.
    nonisolated static func neighbour(of id: String, in ids: [String]) -> String? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }

    @MainActor func hintState(store: OpenNOWStore) -> ConsoleGridHintState {
        if isSearching { return .searching }
        guard let game = selectedGame else { return .none }
        return .game(pinned: store.isFavorite(game))
    }

    // MARK: Search

    /// View, or A on the search capsule: the search field takes text.
    func beginSearch() {
        guard !isFilterOpen else { return }
        isSearching = true
    }

    /// A or B while searching, the keyboard's Search key, or the field losing focus: focus goes
    /// back to the grid (`LibraryScreen.qml` VirtualKeyboard `onAccepted`, `onCanceled`).
    func endSearch(navigator: ConsoleFocusNavigator) {
        guard isSearching else { return }
        isSearching = false
        if let game = selectedGame {
            navigator.requestFocus(Self.posterID(game))
        }
    }

    /// Leaving the page: the field lets go of the keyboard, and focus stays where the next page puts it.
    func cancelSearch() {
        isSearching = false
    }

    // MARK: Filter & sort

    func openFilters() {
        isSearching = false
        filterSection = nil
        isFilterOpen = true
    }

    func closeFilters() {
        isFilterOpen = false
        filterSection = nil
    }

    /// A on a section: its options, with focus on the current one.
    func openSection(_ section: FilterSection, navigator: ConsoleFocusNavigator) {
        filterSection = section
        navigator.requestSheetFocus(Self.optionFocusID(section, currentOption(section)))
    }

    /// B or the escape gesture: from a section's options back to the sections, focusing the one
    /// they came from. Returns false at the sections, where the sheet closes.
    func back(navigator: ConsoleFocusNavigator) -> Bool {
        guard let section = filterSection else { return false }
        filterSection = nil
        navigator.requestSheetFocus(section.focusID)
        return true
    }

    func options(_ section: FilterSection) -> [FilterOption] {
        switch section {
        case .sort:
            return LibraryOrder.allCases.map { FilterOption(id: $0.rawValue, label: $0.title) }
        case .store:
            var stores = presentation.stores
            if let selected = criteria.storefront, !stores.contains(selected) { stores.append(selected) }
            return [FilterOption(id: Self.allOptionID, label: "All stores")]
                + stores.map { FilterOption(id: $0, label: storeDisplayName($0)) }
        case .genre:
            var genres = presentation.genres
            if let selected = criteria.genre, !genres.contains(selected) { genres.append(selected) }
            return [FilterOption(id: Self.allOptionID, label: "All genres")]
                + genres.map { FilterOption(id: $0, label: $0) }
        case .show:
            return [FilterOption(id: Self.allOptionID, label: "All library games"),
                    FilterOption(id: "favourites", label: "Favourites")]
        }
    }

    func currentOption(_ section: FilterSection) -> String {
        switch section {
        case .sort: return criteria.order.rawValue
        case .store: return criteria.storefront ?? Self.allOptionID
        case .genre: return criteria.genre ?? Self.allOptionID
        case .show: return criteria.favoritesOnly ? "favourites" : Self.allOptionID
        }
    }

    func value(_ section: FilterSection) -> String {
        let current = currentOption(section)
        return options(section).first { $0.id == current }?.label ?? current
    }

    /// What a section is for, under the sheet's title while its options show.
    func description(_ section: FilterSection?) -> String {
        guard section == .show else { return "The grid updates behind the sheet as you choose." }
        return "Your GeForce NOW favourites, the same on every device."
    }

    /// The pill's summary (`LibraryScreen.qml` `filterSummary`): Favourites when on, then the
    /// store, the genre and the sort.
    var filterSummary: String {
        let parts = (criteria.favoritesOnly ? [value(.show)] : []) + [value(.store), value(.genre), value(.sort)]
        return parts.joined(separator: " · ")
    }

    var canReset: Bool { criteria.isNarrowedBeyondSearch || criteria.order != LibraryScreenCriteria().order }

    /// Choosing an option applies it at once; the grid goes back to its first game, as desktop's
    /// `applyFilter` does.
    func choose(_ section: FilterSection, _ option: String) {
        var updated = criteria
        let all = option == Self.allOptionID
        switch section {
        case .sort: updated.order = LibraryOrder(rawValue: option) ?? updated.order
        case .store: updated.storefront = all ? nil : option
        case .genre: updated.genre = all ? nil : option
        case .show: updated.favoritesOnly = !all
        }
        guard updated != criteria else { return }
        criteria = updated
        selectedID = nil
    }

    /// X in the sheet: every filter and the sort back to their defaults; the search stays, as on
    /// desktop.
    func resetFilters() {
        let reset = LibraryScreenCriteria(query: criteria.query)
        guard reset != criteria else { return }
        criteria = reset
        selectedID = nil
    }
}

private extension LibraryScreenCriteria {
    init(query: String) {
        self.init()
        self.query = query
    }

    /// Narrowed by more than the search text.
    var isNarrowedBeyondSearch: Bool { hasFilters || favoritesOnly }
}

// MARK: - Library page

/// Console Library (§5.6, `LibraryScreen.qml`): a search capsule with the View glyph, the Filter &
/// sort pill with its summary and the count, then the poster grid. On iPad a details side panel
/// describes the focused game (publisher and genre, title, owned line, AVAILABLE ON, description,
/// and the A and Y actions); an iPhone in landscape has no room for it, so the focused poster
/// shows its title instead.
///
/// Controller map (§5.5): View Search, Y Add to favourites / Remove from favourites, A Details, X Details
/// too. The pill is a focus stop A opens.
struct ConsoleLibraryView: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var library: ConsoleLibraryModel
    @ObservedObject var presentation: LibraryPresentationModel
    var controllerConnected = true
    let onOpenDetails: (CloudGame) -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.openNowSearchRequest) private var searchRequest
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool

    init(navigator: ConsoleFocusNavigator, library: ConsoleLibraryModel, controllerConnected: Bool = true,
         onOpenDetails: @escaping (CloudGame) -> Void) {
        self.navigator = navigator
        self.library = library
        presentation = library.presentation
        self.controllerConnected = controllerConnected
        self.onOpenDetails = onOpenDetails
    }

    /// The side panel needs the room an iPad gives it; a narrow iPad window drops it as a phone does.
    static func showsPanel(metrics: ConsoleMetrics, width: CGFloat) -> Bool {
        metrics.isPad && width >= 760
    }

    var body: some View {
        GeometryReader { proxy in
            let panel = Self.showsPanel(metrics: metrics, width: proxy.size.width)
            VStack(alignment: .leading, spacing: metrics.isPad ? 14 : 6) {
                controls
                HStack(alignment: .top, spacing: metrics.isPad ? 20 : 0) {
                    content(showsTitles: !panel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if panel {
                        detailPanel
                            .frame(width: min(342, proxy.size.width * 0.36))
                            .padding(.top, 10)
                    }
                }
            }
        }
        .onAppear {
            library.update(store: store)
            // Desktop's Library opens on its grid, at the game it last showed. After the shell
            // has switched the navigator to this page, so the request is not dropped with the
            // page it was made on.
            DispatchQueue.main.async { focusGrid() }
        }
        .onChangeCompat(of: presentation.items.isEmpty) { empty in
            // The games arrived after the page did: focus was on the search capsule, the only stop.
            guard !empty, navigator.focusedID == nil || navigator.focusedID == ConsoleLibraryModel.searchFocusID
            else { return }
            focusGrid()
        }
        .onChangeCompat(of: store.catalogRevision) { _ in library.update(store: store) }
        .onChangeCompat(of: store.user?.userId) { _ in library.update(store: store) }
        .onChangeCompat(of: store.settings.favoriteGameIds) { _ in library.update(store: store) }
        .onChangeCompat(of: library.criteria) { _ in library.update(store: store) }
        .onChangeCompat(of: navigator.focusedID) { id in
            if navigator.region == .page { library.noteFocus(id) }
        }
        .onChangeCompat(of: searchRequest) { _ in library.beginSearch() }
        .onChangeCompat(of: library.isSearching) { searching in
            if searchFocused != searching { searchFocused = searching }
        }
        .onChangeCompat(of: searchFocused) { focused in
            if focused, !library.isSearching {
                library.beginSearch()
            } else if !focused, library.isSearching {
                library.endSearch(navigator: navigator)
            }
        }
    }

    /// How a page item draws. While the search field takes text the keyboard has focus, so the
    /// item the navigator holds draws parked (`LibraryScreen.qml:368-369`): one ring, the capsule's.
    private func pageFocus(of id: String) -> OpenNOWConsoleFocus {
        let focus = navigator.focus(of: id)
        return library.isSearching && focus == .focused ? .parked : focus
    }

    private func focusGrid() {
        guard !library.isSearching, let game = library.selectedGame else { return }
        navigator.requestFocus(ConsoleLibraryModel.posterID(game))
    }

    // MARK: Search row

    private var controls: some View {
        HStack(spacing: metrics.isPad ? 10 : 8) {
            searchCapsule
                .frame(width: metrics.isPad ? 308 : 220)
            filterPill
                .frame(maxWidth: metrics.isPad ? 434 : 320, alignment: .leading)
            Spacer(minLength: 4)
            if let count = presentation.headerSubtitle {
                Text(count.uppercased())
                    .font(OpenNOWFont.mono(metrics.isPad ? 12 : 11, relativeTo: .caption))
                    .tracking(1.2)
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, (19 * metrics.scale).rounded())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var searchCapsule: some View {
        let id = ConsoleLibraryModel.searchFocusID
        let focus: OpenNOWConsoleFocus = library.isSearching ? .focused : navigator.focus(of: id)
        let height = metrics.controlHeight
        return HStack(spacing: metrics.isPad ? 10 : 8) {
            if controllerConnected {
                // A label for the View button, not a target: a tap anywhere on the capsule searches.
                ControllerGlyph(button: .view, size: metrics.isPad ? 21 : 18)
                    .accessibilityHidden(true)
            }
            OpenNOWIcon(.search, size: metrics.isPad ? 15 : 14, relativeTo: .subheadline)
                .foregroundStyle(theme.textMuted)
            TextField("Search your library", text: $library.criteria.query)
                .focused($searchFocused)
                .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .bold, relativeTo: .subheadline))
                .foregroundStyle(theme.label)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { library.endSearch(navigator: navigator) }
                .accessibilityLabel("Search games")
        }
        .padding(.leading, metrics.isPad ? 11 : 9)
        .padding(.trailing, 14)
        .frame(height: height)
        .background(theme.glass, in: Capsule())
        .openNowFocusFrame(radius: height / 2, focus: focus)
        .contentShape(Capsule())
        .onTapGesture { library.beginSearch() }
        .consoleFocusable(id: id, onActivate: { library.beginSearch() })
    }

    private var filterPill: some View {
        let id = ConsoleLibraryModel.filterFocusID
        // Parked while its sheet is open (`LibraryScreen.qml:245-249`), however the sheet was opened.
        let focus: OpenNOWConsoleFocus = library.isFilterOpen ? .parked : pageFocus(of: id)
        return ConsoleFilterPill(summary: library.filterSummary, focus: focus) {
            library.openFilters()
        }
        .consoleFocusable(id: id, onActivate: { library.openFilters() })
    }

    // MARK: Grid

    @ViewBuilder
    private func content(showsTitles: Bool) -> some View {
        if presentation.totalCount == 0 && (store.isLoadingGames || presentation.isUpdating) {
            notice("Loading your library…", message: nil)
        } else if presentation.totalCount == 0, let error = store.catalogError {
            notice("Couldn’t load your library", message: error, retry: true)
        } else if presentation.items.isEmpty {
            if library.criteria.isNarrowed {
                notice("No games match these filters", message: "Change the search or open Filter & sort to reset.")
            } else {
                notice("Make This Library Yours", message: store.accountConnectors.contains(where: \.isLinked)
                       ? "Your linked stores haven’t returned any owned games yet. Refresh your library, or add a game manually."
                       : "Link your game stores to bring your owned games together, or add a GeForce NOW game manually.")
            }
        } else {
            ConsolePosterGrid(games: library.games, navigator: navigator, grid: library.grid) { game in
                poster(game, showsTitle: showsTitles)
            } footer: {
                EmptyView()
            }
        }
    }

    private func poster(_ game: CloudGame, showsTitle: Bool) -> some View {
        let id = ConsoleLibraryModel.posterID(game)
        let focus = pageFocus(of: id)
        let pinned = store.isFavorite(game)
        return OpenNOWConsolePoster(game: game, isPinned: pinned, showsTitle: showsTitle && focus.isHighlighted,
                                    focus: focus) {
            navigator.requestFocus(id)
            onOpenDetails(game)
        }
        .consoleFocusable(id: id, onActivate: { onOpenDetails(game) }, onContext: { onOpenDetails(game) },
                          onSecondary: { togglePin(game) })
        .accessibilityAction(named: pinned ? "Remove from favourites" : "Add to favourites") { togglePin(game) }
    }

    private func togglePin(_ game: CloudGame) {
        let pinned = store.isFavorite(game)
        library.focusPastUnpinned(game, store: store, navigator: navigator)
        store.toggleFavorite(game)
        UIAccessibility.post(notification: .announcement, argument: pinned ? "Removed from favourites" : "Added to favourites")
    }

    /// Loading, failure and empty grids (`LibraryScreen.qml:379-412`). The failure offers Try
    /// again, which is a focus stop.
    private func notice(_ title: String, message: String?, retry: Bool = false) -> some View {
        VStack(spacing: 10) {
            if title.hasPrefix("Loading") {
                ProgressView().tint(theme.textMuted)
            }
            Text(title)
                .font(OpenNOWFont.nunito(metrics.isPad ? 21 : 17, .black, relativeTo: .title3))
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .semiBold, relativeTo: .subheadline))
                    .foregroundStyle(theme.textMuted)
            }
            if retry {
                let id = ConsoleLibraryModel.retryFocusID
                Button("Try again") { Task { await store.refreshCatalog() } }
                    .buttonStyle(.openNowPrimary)
                    .openNowFocusFrame(radius: 26, focus: pageFocus(of: id), showsIdleBorder: false)
                    .consoleFocusable(id: id, onActivate: { Task { await store.refreshCatalog() } })
                    .fixedSize()
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 520)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Side panel

    private var detailPanel: some View {
        let game = library.selectedGame
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    panelCopy(game)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            if let game {
                theme.seam.frame(height: 1).padding(.vertical, 8)
                panelAction(.a, "Open details & play", glyph: .play) { onOpenDetails(game) }
                panelAction(.y, store.isFavorite(game) ? "Remove from favourites" : "Add to favourites", glyph: .star) {
                    togglePin(game)
                }
            }
        }
        .padding(26)
        .frame(maxHeight: .infinity, alignment: .top)
        .openNowGlass(radius: 28)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func panelCopy(_ game: CloudGame?) -> some View {
        Text(game.flatMap(OpenNOWConsoleStores.publisherLine) ?? "GEFORCE NOW LIBRARY")
            .openNowOverline(12)
            .foregroundStyle(theme.textMuted)
        Text(game?.title ?? "Pick a game")
            .font(OpenNOWFont.nunito(28, .black, relativeTo: .title))
            .tracking(-0.56)
            .foregroundStyle(theme.label)
            .lineLimit(2)
            .padding(.top, 2)
            .accessibilityAddTraits(.isHeader)
        if let game {
            if let owned = OpenNOWConsoleStores.ownedStore(game) {
                HStack(spacing: 6) {
                    Circle().fill(theme.mint).frame(width: 7, height: 7)
                    Text("In your \(owned) library")
                        .font(OpenNOWFont.nunito(13, .extraBold, relativeTo: .footnote))
                        .foregroundStyle(colorScheme == .light ? theme.successText : theme.mint)
                }
                .padding(.top, 11)
            }
            let stores = OpenNOWConsoleStores.stores(for: game)
            if !stores.isEmpty {
                Text("AVAILABLE ON")
                    .openNowOverline(11)
                    .foregroundStyle(theme.textMuted)
                    .padding(.top, 14)
                OpenNOWWrapLayout(spacing: 6, rowPitch: 38) {
                    ForEach(stores, id: \.self) { OpenNOWConsoleStoreChip(store: $0) }
                }
                .padding(.top, 6)
            }
            if let description = (game.longDescription ?? game.summary)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                Text(description)
                    .font(OpenNOWFont.nunito(13, .semiBold, relativeTo: .subheadline))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(4)
                    .padding(.top, 14)
            }
        }
    }

    /// A row the panel offers for touch too (`LibraryScreen.qml:535-555`): the button's glyph
    /// with a controller, its Lucide icon without one.
    private func panelAction(_ button: ControllerButton, _ title: String, glyph: OpenNOWGlyph,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if controllerConnected {
                    ControllerGlyph(button: button, size: 21)
                } else {
                    OpenNOWIcon(glyph, size: 16, relativeTo: .subheadline)
                        .frame(width: 21)
                }
                Text(title)
                    .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                    .lineLimit(1)
            }
            .foregroundStyle(theme.label)
            .frame(maxWidth: .infinity, minHeight: OpenNOWSpacing.hitTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Filter & sort pill

/// The Filter & sort pill (`LibraryScreen.qml:228-286`): the sliders glyph, "Filter & sort", a
/// seam, then the summary in `textMuted`. The pill hugs its content up to the width it is
/// offered; past that the summary truncates at its end, never cut off mid-glyph.
struct ConsoleFilterPill: View {
    let summary: String
    var focus: OpenNOWConsoleFocus = .idle
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        let height = metrics.controlHeight
        Button(action: action) {
            HStack(spacing: metrics.isPad ? 9 : 7) {
                OpenNOWIcon(.sliders, size: metrics.isPad ? 16 : 14, relativeTo: .subheadline)
                Text("Filter & sort")
                    .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .black, relativeTo: .subheadline))
                    .lineLimit(1)
                    .fixedSize()
                theme.seam.frame(width: 1, height: metrics.isPad ? 18 : 16)
                Text(summary)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .bold, relativeTo: .subheadline))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(theme.label)
            .padding(.horizontal, metrics.isPad ? 11 : 10)
            .frame(height: height)
            .background(theme.glass, in: Capsule())
            .openNowFocusFrame(radius: height / 2, focus: focus)
            .contentShape(Capsule())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .accessibilityLabel("Filter and sort: \(summary)")
    }
}

// MARK: - Filter & sort sheet

/// The console Filter & sort sheet (`ConsoleFilterSheet.qml`): LIBRARY / Filter & sort, then the
/// sections, each with its current value; A on one lists its options with the current one marked,
/// and choosing applies it at once behind the sheet. B goes back to the sections, then closes; X
/// resets every filter. Desktop shows the two lists side by side; here they are one after the
/// other, so the sheet works at the iPhone's width and at large text sizes, and the D-pad only
/// ever moves up and down.
struct ConsoleLibraryFilterSheet: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var library: ConsoleLibraryModel
    @ObservedObject var presentation: LibraryPresentationModel

    @Environment(\.openNowConsoleMetrics) private var metrics

    init(navigator: ConsoleFocusNavigator, library: ConsoleLibraryModel) {
        self.navigator = navigator
        self.library = library
        presentation = library.presentation
    }

    var body: some View {
        let section = library.filterSection
        VStack(alignment: .leading, spacing: metrics.isPad ? 18 : 12) {
            OpenNOWSideSheetHeader(eyebrow: section.map { "LIBRARY · \($0.title.uppercased())" } ?? "LIBRARY",
                                   title: "Filter & sort", subtitle: library.description(section))
            VStack(spacing: 2) {
                if let section {
                    row(ConsoleLibraryModel.sheetBackFocusID, "Back to sections", systemImage: "chevron.left",
                        accessory: .none) {
                        _ = library.back(navigator: navigator)
                    }
                    ForEach(library.options(section)) { option in
                        let current = library.currentOption(section) == option.id
                        row(ConsoleLibraryModel.optionFocusID(section, option.id), option.label,
                            accessory: current ? .value("Current") : .none, isSelected: current) {
                            library.choose(section, option.id)
                        }
                    }
                } else {
                    ForEach(ConsoleLibraryModel.FilterSection.allCases) { section in
                        row(section.focusID, section.title, summary: library.value(section)) {
                            library.openSection(section, navigator: navigator)
                        }
                    }
                    if library.canReset {
                        row(ConsoleLibraryModel.sheetResetFocusID, "Reset all",
                            summary: "Every filter and the sort go back to their defaults", accessory: .none,
                            action: reset)
                    }
                }
            }
        }
    }

    private func row(_ id: String, _ title: String, summary: String? = nil, systemImage: String? = nil,
                     accessory: OpenNOWListRow.Accessory = .chevron, isSelected: Bool = false,
                     action: @escaping () -> Void) -> some View {
        OpenNOWListRow(title: title, summary: summary, systemImage: systemImage, accessory: accessory,
                       isSelected: isSelected, consoleFocus: navigator.focus(of: id), action: action)
            .consoleFocusable(id: id, region: .sheet, onActivate: action, onContext: reset)
    }

    /// A on Reset all, or X anywhere: the row goes once nothing is left to reset, so focus moves
    /// first to the section above it.
    private func reset() {
        if navigator.focusedID == ConsoleLibraryModel.sheetResetFocusID,
           let last = ConsoleLibraryModel.FilterSection.allCases.last {
            navigator.requestSheetFocus(last.focusID)
        }
        library.resetFilters()
    }
}

/// The Filter & sort sheet's controller footer (`ConsoleFilterSheet.qml`): A Choose, B Back (or
/// Done at the sections) and X Reset all.
struct ConsoleFilterSheetHintFooter: View {
    let inSection: Bool

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.isPad ? 12 : 8) {
            theme.seam.frame(height: 1)
            OpenNOWHintGroup(hints: [OpenNOWHint(.a, "Choose"), OpenNOWHint(.b, inSection ? "Back" : "Done"),
                                     OpenNOWHint(.x, "Reset all")])
        }
    }
}
