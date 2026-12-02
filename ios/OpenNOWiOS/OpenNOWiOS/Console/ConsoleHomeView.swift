import SwiftUI

// MARK: - Layout

/// Where console Home's tiles go (`HomeScreen.qml:34-75`): the pinned games in `favoriteGameIds`
/// order, row by row, each one column wide or two when its tile is wide, and a wide tile that
/// does not fit at the end of a row starting the next one. The Add a game tile follows the last
/// game, or sits alone, centred on the second row, when nothing is pinned. Desktop has 8 columns
/// and at most 3 rows; iOS uses as many columns as fit, up to 8, and scrolls instead of stopping
/// at 3 rows (§5.6).
struct ConsoleHomeLayout: Equatable {
    /// A pinned game: its id in `favoriteGameIds` and whether its tile is wide.
    struct Tile: Equatable {
        let id: String
        let wide: Bool
    }

    struct Item: Equatable {
        /// The game's id, or nil for the Add a game tile.
        let id: String?
        let row: Int
        /// Fractional only for the lone Add tile, which desktop centres between two columns.
        let column: Double
        let span: Int

        var isAdd: Bool { id == nil }
    }

    static let maxColumns = 8

    let columns: Int
    let items: [Item]

    init(tiles: [Tile], columns: Int) {
        let columns = max(1, min(Self.maxColumns, columns))
        self.columns = columns
        var items: [Item] = []
        var row = 0
        var column = 0
        for tile in tiles {
            // A single column cannot hold a wide tile; it is drawn square there.
            let span = tile.wide && columns >= 2 ? 2 : 1
            if column + span > columns {
                row += 1
                column = 0
            }
            items.append(Item(id: tile.id, row: row, column: Double(column), span: span))
            column += span
        }
        if column >= columns {
            row += 1
            column = 0
        }
        if tiles.isEmpty {
            items.append(Item(id: nil, row: 1, column: Double(columns - 1) / 2, span: 1))
        } else {
            items.append(Item(id: nil, row: row, column: Double(column), span: 1))
        }
        self.items = items
    }

    var rowCount: Int { (items.map(\.row).max() ?? 0) + 1 }

    /// How many columns of tiles fit across `width`, up to 8.
    static func columns(fitting width: CGFloat, metrics: ConsoleMetrics) -> Int {
        max(1, min(maxColumns, Int((width + metrics.tileGap) / metrics.tilePitch)))
    }

    /// The item a D-pad press goes to from `index` (`HomeScreen.qml` `directionalIndex`): left
    /// and right stay in the row, up and down take the nearest row and then the nearest column.
    /// Returns `index` when nothing is that way.
    func index(from index: Int, _ direction: ConsoleDirection) -> Int {
        guard items.indices.contains(index) else { return index }
        let origin = items[index]
        var best = index
        var bestScore = Double.greatestFiniteMagnitude
        for (candidateIndex, candidate) in items.enumerated() where candidateIndex != index {
            let valid: Bool
            let primary: Double
            var secondary = 0.0
            switch direction {
            case .left, .right:
                valid = candidate.row == origin.row
                    && (direction == .left ? candidate.column < origin.column : candidate.column > origin.column)
                primary = abs(candidate.column - origin.column)
            case .up, .down:
                valid = direction == .up ? candidate.row < origin.row : candidate.row > origin.row
                primary = Double(abs(candidate.row - origin.row))
                secondary = abs(candidate.column - origin.column)
            }
            let score = primary * 100 + secondary
            if valid, score < bestScore {
                bestScore = score
                best = candidateIndex
            }
        }
        return best
    }

    /// Move mode (`HomeScreen.qml` `reorderPreview`): `moving` takes the place of the tile the
    /// press points at, in `order` (all pinned ids, which may include games the catalog does not
    /// have). Nil when the press points at nothing or at the Add tile.
    func reordered(_ order: [String], moving: String, _ direction: ConsoleDirection) -> [String]? {
        guard let current = items.firstIndex(where: { $0.id == moving }) else { return nil }
        let target = index(from: current, direction)
        guard target != current, let targetID = items[target].id,
              let source = order.firstIndex(of: moving), let destination = order.firstIndex(of: targetID) else {
            return nil
        }
        var updated = order
        updated.remove(at: source)
        updated.insert(moving, at: destination)
        return updated
    }
}

/// Places console Home's tiles on the layout's grid at the console pitch, centred across the
/// width it is offered. Subviews keep their order, so VoiceOver reads tiles as they are laid out.
private struct ConsoleHomeGridLayout: Layout {
    let columns: Int
    let rows: Int
    let pitch: CGFloat
    let gap: CGFloat

    private var size: CGSize {
        CGSize(width: CGFloat(columns) * pitch - gap, height: CGFloat(rows) * pitch - gap)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: max(size.width, proposal.width ?? 0), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let originX = bounds.minX + max(0, (bounds.width - size.width) / 2)
        for subview in subviews {
            let cell = subview[ConsoleHomeCellKey.self]
            subview.place(at: CGPoint(x: originX + CGFloat(cell.column) * pitch,
                                      y: bounds.minY + CGFloat(cell.row) * pitch),
                          anchor: .topLeading, proposal: .unspecified)
        }
    }
}

private struct ConsoleHomeCellKey: LayoutValueKey {
    static let defaultValue: (row: Int, column: Double) = (0, 0)
}

// MARK: - State

/// What console Home's hints describe (§5.5): a game tile, the Add tile, move mode, or the Edit
/// Home tile sheet.
enum ConsoleHomeHintState: Equatable {
    case tile
    case add
    case move
    case editing
}

/// Console Home's editing state, shared by the page, the shell (hints, the Edit Home tile sheet)
/// and the controller routing (move mode takes the D-pad, A and B).
@MainActor
final class ConsoleHomeModel: ObservableObject {
    /// The game the Edit Home tile sheet is open for, by `favoriteGameIds` id.
    @Published private(set) var editingID: String?
    /// The pinned ids in the order move mode is previewing.
    @Published private(set) var moveOrder: [String]?
    @Published private(set) var movingID: String?
    /// The columns the grid last laid out, which move mode's D-pad steps over.
    var columns = ConsoleHomeLayout.maxColumns

    var isMoving: Bool { movingID != nil }
    var isEditing: Bool { editingID != nil }

    static let moveAnnouncement = "Move mode. Use the D-pad, press A to place, or B to cancel."

    /// X or Menu on a game tile.
    func openEditMenu(_ game: CloudGame) {
        guard !isMoving else { return }
        editingID = game.id
    }

    func closeEditMenu() {
        editingID = nil
    }

    /// The sheet's Move tile: picks up the tile being edited.
    func beginMove(pinned: [String]) {
        guard let editingID else { return }
        moveOrder = pinned
        movingID = editingID
        self.editingID = nil
        Self.announce(Self.moveAnnouncement)
    }

    /// One D-pad press in move mode: the tile swaps into the place it points at.
    func moveTile(_ direction: ConsoleDirection, store: OpenNOWStore) {
        guard let movingID, let order = moveOrder else { return }
        let layout = ConsoleHomeView.layout(ids: order, store: store, columns: columns)
        if let updated = layout.reordered(order, moving: movingID, direction) {
            moveOrder = updated
        }
    }

    /// A (or a tap) in move mode: the new order is saved.
    func commitMove(store: OpenNOWStore) {
        guard let order = moveOrder else { return }
        store.setHomeOrder(order)
        endMove()
        Self.announce("Home layout saved")
    }

    /// B in move mode: the tiles go back.
    func cancelMove() {
        guard isMoving else { return }
        endMove()
        Self.announce("Home move cancelled")
    }

    /// Controller input while a tile is picked up (`HomeScreen.qml` `handleTileKey`): the D-pad
    /// moves it, A places it and B cancels. Every other button is held back, so nothing else
    /// happens to a half-moved Home. Returns false when not moving.
    func handleMove(_ event: ConsoleControllerEvent, store: OpenNOWStore) -> Bool {
        guard isMoving else { return false }
        switch event {
        case .move(let direction): moveTile(direction, store: store)
        case .press(.a): commitMove(store: store)
        case .press(.b): cancelMove()
        case .press: break
        }
        return true
    }

    /// Leaving Home drops the sheet and any unplaced move, as desktop's screen does.
    func reset() {
        editingID = nil
        endMove()
    }

    private func endMove() {
        moveOrder = nil
        movingID = nil
    }

    static func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}

// MARK: - Page

/// Console Home, "My games" (§5.6, `HomeScreen.qml`): a hero header for the focused tile
/// (store · genre overline, title, owned line in mint), and below it a glass panel holding the
/// pinned games as square or wide tiles, ending with the Add a game tile. X or Menu on a tile
/// opens the Edit Home tile sheet (presented by the shell); move mode dims the other tiles to 58 %
/// and swaps the header for the move instructions.
struct ConsoleHomeView: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var home: ConsoleHomeModel
    let onOpenDetails: (CloudGame) -> Void
    let onAddGame: () -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let addFocusID = "home.add"

    static func tileFocusID(_ id: String) -> String { "home.game.\(id)" }

    static func tileFocusID(_ game: CloudGame) -> String { tileFocusID(game.id) }

    // MARK: Data

    /// The pinned games the catalog knows, in `ids` order.
    @MainActor static func games(ids: [String], store: OpenNOWStore) -> [CloudGame] {
        let byId = store.catalogPresentation.homeFavoriteGamesByID
        return ids.compactMap { byId[$0] }
    }

    /// The pinned games, in `favoriteGameIds` order (§5.6).
    @MainActor static func homeGames(store: OpenNOWStore) -> [CloudGame] {
        games(ids: store.settings.favoriteGameIds, store: store)
    }

    @MainActor static func layout(ids: [String], store: OpenNOWStore, columns: Int) -> ConsoleHomeLayout {
        ConsoleHomeLayout(tiles: games(ids: ids, store: store).map {
            ConsoleHomeLayout.Tile(id: $0.id, wide: store.homeTileSize(for: $0) == .wide)
        }, columns: columns)
    }

    /// What the header, the hints and the backdrop describe: the page's focused item, or the item
    /// parked while the pill or a sheet has focus. Before focus settles, the first tile.
    enum Selection: Equatable {
        case game(CloudGame)
        case add
        case empty
    }

    @MainActor static func selection(store: OpenNOWStore, navigator: ConsoleFocusNavigator) -> Selection {
        let games = homeGames(store: store)
        guard !games.isEmpty else { return .empty }
        let id = navigator.region == .page ? navigator.focusedID : navigator.parkedID
        if id == addFocusID { return .add }
        return .game(games.first { tileFocusID($0) == id } ?? games[0])
    }

    @MainActor static func hintState(store: OpenNOWStore, navigator: ConsoleFocusNavigator,
                                     home: ConsoleHomeModel) -> ConsoleHomeHintState {
        if home.isMoving { return .move }
        if home.isEditing { return .editing }
        switch selection(store: store, navigator: navigator) {
        case .game: return .tile
        case .add, .empty: return .add
        }
    }

    /// The store a game is owned on, for "Owned on <store>" (`ConsoleStores.ownedStore`).
    static func ownedStore(_ game: CloudGame) -> String? {
        OpenNOWPosterLauncher.launchers(for: game).first(where: \.owned).map { storeDisplayName($0.store) }
    }

    /// "STORE · GENRE", as `HomeScreen.qml` `headerEyebrow` (the overline style uppercases it).
    static func eyebrow(_ game: CloudGame) -> String {
        let genre = game.genre.trimmingCharacters(in: .whitespacesAndNewlines)
        return [storeDisplayName(OpenNOWGameTile.store(for: game)),
                genre.isEmpty || genre == "Cloud Game" ? nil : genre]
            .compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Body

    var body: some View {
        let ids = home.moveOrder ?? store.settings.favoriteGameIds
        let games = Self.games(ids: ids, store: store)
        VStack(alignment: .leading, spacing: metrics.isPad ? 11 : 8) {
            ZStack(alignment: .leading) {
                header(Self.selection(store: store, navigator: navigator))
                    .opacity(home.isMoving ? 0 : 1)
                    .accessibilityHidden(home.isMoving)
                if home.isMoving {
                    moveBanner
                }
            }
            .padding(.horizontal, 2)
            grid(games: games, order: ids)
        }
        .onChangeCompat(of: games.isEmpty) { empty in
            // The pins arrived after Home did (the catalog was still loading): the Add tile was
            // all there was to focus, so focus goes to the first tile, as desktop's Home opens on
            // its first item.
            guard !empty, let first = games.first, pageItemID == Self.addFocusID else { return }
            navigator.requestFocus(Self.tileFocusID(first))
        }
    }

    /// The page item focus is on, or that is parked under the pill or a sheet.
    private var pageItemID: String? {
        navigator.region == .page ? navigator.focusedID : navigator.parkedID
    }

    // MARK: Header

    private func header(_ selection: Selection) -> some View {
        let overline: String
        let title: String
        var owned: String?
        switch selection {
        case .game(let game):
            overline = Self.eyebrow(game)
            title = game.title
            owned = Self.ownedStore(game)
        case .add:
            overline = "ADD A GAME"
            title = "Pin a game from Library"
        case .empty:
            overline = "HOME"
            title = "Your Home is ready"
        }
        return HStack(alignment: .lastTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(overline)
                    .openNowOverline()
                    .foregroundStyle(theme.textMuted)
                Text(title)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 32 : 24, .black, relativeTo: .largeTitle))
                    .tracking(metrics.isPad ? -0.64 : -0.48)
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let owned {
                HStack(spacing: 6) {
                    Circle().fill(theme.mint).frame(width: 7, height: 7)
                    Text("Owned on \(owned)")
                        .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .extraBold, relativeTo: .footnote))
                        .foregroundStyle(colorScheme == .light ? theme.successText : theme.mint)
                        .lineLimit(1)
                }
                .padding(.bottom, 4)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // The focused tile says the same to VoiceOver (title, store, ownership), as desktop
        // leaves the header out of the accessibility tree.
        .accessibilityHidden(true)
    }

    private var moveBanner: some View {
        Text("MOVE TILE  ·  D-PAD MOVE  ·  A PLACE  ·  B CANCEL")
            .font(OpenNOWFont.mono(metrics.isPad ? 12 : 11, relativeTo: .caption))
            .tracking(1)
            .foregroundStyle(theme.label)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, metrics.isPad ? 19 : 14)
            .frame(minHeight: metrics.isPad ? 40 : 32)
            .background(theme.glassStrong, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.face, lineWidth: 2))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel(ConsoleHomeModel.moveAnnouncement)
    }

    // MARK: Grid

    private func grid(games: [CloudGame], order: [String]) -> some View {
        let padding: CGFloat = metrics.isPad ? 17 : 12
        return GeometryReader { proxy in
            let columns = ConsoleHomeLayout.columns(fitting: proxy.size.width - padding * 2, metrics: metrics)
            let layout = ConsoleHomeLayout(tiles: games.map {
                ConsoleHomeLayout.Tile(id: $0.id, wide: store.homeTileSize(for: $0) == .wide)
            }, columns: columns)
            let byID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            ScrollViewReader { scroller in
                ScrollView {
                    ZStack(alignment: .top) {
                        if games.isEmpty {
                            Text("Pin games from Library to build your own layout")
                                .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .bold, relativeTo: .subheadline))
                                .foregroundStyle(theme.textMuted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, minHeight: metrics.squareTile)
                        }
                        ConsoleHomeGridLayout(columns: layout.columns, rows: layout.rowCount,
                                              pitch: metrics.tilePitch, gap: metrics.tileGap) {
                            ForEach(Array(layout.items.enumerated()), id: \.element.id) { index, item in
                                cell(item, game: item.id.flatMap { byID[$0] }, layout: layout, index: index)
                                    .layoutValue(key: ConsoleHomeCellKey.self, value: (item.row, item.column))
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                    .padding(padding)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .consoleScrollFollowsFocus(navigator, region: .page, scroller: scroller)
                .onChangeCompat(of: home.moveOrder) { _ in
                    guard let movingID = home.movingID else { return }
                    withAnimation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion)) {
                        scroller.scrollTo(Self.tileFocusID(movingID))
                    }
                }
            }
            .onAppear { home.columns = columns }
            .onChangeCompat(of: columns) { home.columns = $0 }
        }
        .openNowGlass(radius: metrics.isPad ? 21 : 16)
    }

    @ViewBuilder
    private func cell(_ item: ConsoleHomeLayout.Item, game: CloudGame?, layout: ConsoleHomeLayout, index: Int) -> some View {
        let count = layout.items.count
        if let game {
            let id = Self.tileFocusID(game)
            let focus = navigator.focus(of: id)
            OpenNOWGameTile(kind: .game(game), size: item.span == 2 ? .wide : .square, focus: focus) {
                tapTile(game)
            }
            .consoleFocusable(id: id, onActivate: { activateTile(game) },
                              onContext: { home.openEditMenu(game) })
            .accessibilityValue(Self.ownedStore(game).map { "Owned on \($0)" } ?? "")
            .accessibilityAction(named: "Edit tile") { home.openEditMenu(game) }
            .opacity(home.isMoving && home.movingID != game.id ? 0.58 : 1)
            .animation(OpenNOWMotionToken.tileScale.animation(reduceMotion: reduceMotion), value: home.isMoving)
            .zIndex(focus.isHighlighted ? 1 : 0)
            .accessibilitySortPriority(Double(count - index))
        } else {
            let focus = navigator.focus(of: Self.addFocusID)
            OpenNOWGameTile(kind: .add, focus: focus) {
                // In move mode any tap places the tile, as desktop's click does.
                if home.isMoving {
                    home.commitMove(store: store)
                    return
                }
                navigator.requestFocus(Self.addFocusID)
                addGame()
            }
            .consoleFocusable(id: Self.addFocusID, onActivate: addGame)
            .opacity(home.isMoving ? 0.58 : 1)
            .zIndex(focus.isHighlighted ? 1 : 0)
            .accessibilitySortPriority(Double(count - index))
        }
    }

    // MARK: Actions

    /// A tap: in move mode it places the tile, as desktop's click does; otherwise it focuses the
    /// tile and opens it.
    private func tapTile(_ game: CloudGame) {
        if home.isMoving {
            home.commitMove(store: store)
            return
        }
        navigator.requestFocus(Self.tileFocusID(game))
        onOpenDetails(game)
    }

    private func activateTile(_ game: CloudGame) {
        guard !home.isMoving else { return }
        onOpenDetails(game)
    }

    private func addGame() {
        guard !home.isMoving else { return }
        onAddGame()
    }
}

// MARK: - Edit Home tile sheet

/// The Edit Home tile sheet (§5.5, `HomeTileMenu.qml`): HOME / Edit Home tile / "<Game> · Home
/// position N", then Move tile, Square tile, Wide tile (the current size says so), Game details
/// and Remove from Home. Choosing a size keeps the sheet open, as on desktop.
struct ConsoleHomeTileMenu: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var home: ConsoleHomeModel
    let onOpenDetails: (CloudGame) -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowConsoleMetrics) private var metrics

    private enum Option: String, CaseIterable {
        case move, square, wide, details, remove

        var focusID: String { "home.menu.\(rawValue)" }
    }

    private var game: CloudGame? {
        guard let id = home.editingID else { return nil }
        return store.catalogPresentation.homeFavoriteGamesByID[id]
    }

    var body: some View {
        if let game {
            let size = store.homeTileSize(for: game)
            let layout = ConsoleHomeView.layout(ids: store.settings.favoriteGameIds, store: store, columns: home.columns)
            let position = (layout.items.firstIndex { $0.id == game.id } ?? 0) + 1
            VStack(alignment: .leading, spacing: metrics.isPad ? 18 : 12) {
                OpenNOWSideSheetHeader(eyebrow: "HOME", title: "Edit Home tile",
                                       subtitle: "\(game.title) · Home position \(position)")
                VStack(spacing: 2) {
                    row(.move, "Move tile", summary: "Pick it up, then use the D-pad to place it") {
                        home.beginMove(pinned: store.settings.favoriteGameIds)
                        navigator.requestFocus(ConsoleHomeView.tileFocusID(game))
                    }
                    row(.square, "Square tile", current: size == .square) { setSize(.square, game) }
                    row(.wide, "Wide tile", current: size == .wide) { setSize(.wide, game) }
                    row(.details, "Game details") {
                        home.closeEditMenu()
                        onOpenDetails(game)
                    }
                    row(.remove, "Remove from Home", summary: "Still available in Library") {
                        remove(game, layout: layout)
                    }
                }
            }
        }
    }

    private func row(_ option: Option, _ title: String, summary: String? = nil, current: Bool = false,
                     action: @escaping () -> Void) -> some View {
        OpenNOWListRow(title: title, summary: summary, accessory: current ? .value("Current size") : .none,
                       isSelected: current, consoleFocus: navigator.focus(of: option.focusID), action: action)
            .consoleFocusable(id: option.focusID, region: .sheet, onActivate: action)
    }

    private func setSize(_ size: OpenNOWGameTile.Size, _ game: CloudGame) {
        store.setHomeTileSize(size, for: game)
        ConsoleHomeModel.announce(size == .wide ? "Wide Home tile" : "Square Home tile")
    }

    /// Focus goes to what takes the removed tile's place: the next tile, or the Add tile.
    private func remove(_ game: CloudGame, layout: ConsoleHomeLayout) {
        let index = layout.items.firstIndex { $0.id == game.id } ?? 0
        let next = layout.items.indices.contains(index + 1) ? layout.items[index + 1].id : nil
        home.closeEditMenu()
        store.removeFromHome(game)
        navigator.requestFocus(next.map(ConsoleHomeView.tileFocusID) ?? ConsoleHomeView.addFocusID)
        ConsoleHomeModel.announce("Removed from Home")
    }
}

/// A side sheet's controller footer (`ConsoleChoiceSheet.qml`): a seam, then A Choose and
/// B Cancel.
struct ConsoleSheetHintFooter: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.isPad ? 12 : 8) {
            theme.seam.frame(height: 1)
            OpenNOWHintGroup(hints: [OpenNOWHint(.a, "Choose"), OpenNOWHint(.b, "Cancel")])
        }
    }
}
