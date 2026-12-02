import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3d: console Home's tile layout, the Edit Home tile sheet, move mode, its hints and the
/// focus navigator's side sheet region.
@MainActor
final class ConsoleHomeTests: XCTestCase {
    private static let settingsKey = "OpenNOW.iOS.settings"
    private var savedSettings: Data?

    override func setUp() {
        super.setUp()
        // The store saves what these tests change; keep the host app's own settings.
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
    }

    override func tearDown() {
        if let savedSettings {
            UserDefaults.standard.set(savedSettings, forKey: Self.settingsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.settingsKey)
        }
        super.tearDown()
    }

    private func tiles(_ pattern: String) -> [ConsoleHomeLayout.Tile] {
        pattern.enumerated().map { ConsoleHomeLayout.Tile(id: "g\($0.offset)", wide: $0.element == "W") }
    }

    private func positions(_ layout: ConsoleHomeLayout) -> [String] {
        layout.items.map { "\($0.id ?? "add")@\($0.row),\(String(format: "%g", $0.column))x\($0.span)" }
    }

    private func previewStore(pinned count: Int = 6) -> OpenNOWStore {
        let store = OpenNOWStore()
        store.installDebugStorePreview()
        store.settings.favoriteGameIds = Array(OpenNOWStore.debugStorePreviewGames.map(\.id).prefix(count))
        store.settings.homeTileSizes = [:]
        return store
    }

    // MARK: Layout

    func testHomeTileLayoutMatchesDesktop() {
        // `HomeScreen.qml:34-75` at 8 columns: a wide tile spans two, and one that would cross
        // the edge starts the next row, leaving the last column empty.
        let layout = ConsoleHomeLayout(tiles: tiles("WSSSSSWS"), columns: 8)
        XCTAssertEqual(positions(layout), [
            "g0@0,0x2", "g1@0,2x1", "g2@0,3x1", "g3@0,4x1", "g4@0,5x1", "g5@0,6x1",
            "g6@1,0x2", "g7@1,2x1", "add@1,3x1",
        ])
        XCTAssertEqual(layout.rowCount, 2)

        // A full last row puts the Add tile at the start of the next.
        let full = ConsoleHomeLayout(tiles: tiles("SSSSSSSS"), columns: 8)
        XCTAssertEqual(full.items.last, ConsoleHomeLayout.Item(id: nil, row: 1, column: 0, span: 1))

        // Nothing pinned: the Add tile alone, centred on the second row (desktop's column 3.5).
        let empty = ConsoleHomeLayout(tiles: [], columns: 8)
        XCTAssertEqual(empty.items, [ConsoleHomeLayout.Item(id: nil, row: 1, column: 3.5, span: 1)])
        XCTAssertEqual(ConsoleHomeLayout(tiles: [], columns: 5).items.first?.column, 2)

        // Desktop stops at 3 rows; iOS keeps going and scrolls.
        let many = ConsoleHomeLayout(tiles: tiles(String(repeating: "S", count: 30)), columns: 8)
        XCTAssertEqual(many.rowCount, 4)
        XCTAssertEqual(many.items.count, 31)
    }

    func testHomeTileColumnsFitTheWidth() {
        let pad = ConsoleMetrics.pad, phone = ConsoleMetrics.phone
        // n columns need n × pitch − gap.
        XCTAssertEqual(ConsoleHomeLayout.columns(fitting: 7 * 134 - 10, metrics: pad), 7)
        XCTAssertEqual(ConsoleHomeLayout.columns(fitting: 7 * 134 - 11, metrics: pad), 6)
        XCTAssertEqual(ConsoleHomeLayout.columns(fitting: 5 * 100 - 8, metrics: phone), 5)
        XCTAssertEqual(ConsoleHomeLayout.columns(fitting: 4_000, metrics: pad), 8, "never more than desktop's 8")
        XCTAssertEqual(ConsoleHomeLayout.columns(fitting: 20, metrics: phone), 1)

        // Fewer columns wrap sooner, and one column draws a wide tile square.
        let three = ConsoleHomeLayout(tiles: tiles("SSWS"), columns: 3)
        XCTAssertEqual(positions(three), ["g0@0,0x1", "g1@0,1x1", "g2@1,0x2", "g3@1,2x1", "add@2,0x1"])
        let one = ConsoleHomeLayout(tiles: tiles("W"), columns: 1)
        XCTAssertEqual(one.items.first?.span, 1)
    }

    func testHomeTileDirectionsFollowDesktop() {
        // Row 0: g0 (wide, columns 0-1), g1, g2. Row 1: g3, add.
        let layout = ConsoleHomeLayout(tiles: tiles("WSSS"), columns: 4)
        XCTAssertEqual(layout.index(from: 0, .right), 1)
        XCTAssertEqual(layout.index(from: 1, .left), 0)
        XCTAssertEqual(layout.index(from: 2, .right), 2, "no wrap at the row's end")
        XCTAssertEqual(layout.index(from: 2, .down), 4, "the nearest column in the next row")
        XCTAssertEqual(layout.index(from: 0, .down), 3)
        XCTAssertEqual(layout.index(from: 4, .up), 0, "a tie goes to the first, as desktop's strict compare")
        XCTAssertEqual(layout.index(from: 3, .down), 3)
    }

    // MARK: Sizes

    func testEditTileMenuSetsSize() throws {
        let store = previewStore()
        let game = OpenNOWStore.debugStorePreviewGames[2]
        XCTAssertEqual(store.homeTileSize(for: game), .square, "square unless stored wide")

        store.setHomeTileSize(.wide, for: game)
        XCTAssertEqual(store.settings.homeTileSizes, [catalogStableGameKey(game): "wide"])
        XCTAssertEqual(store.homeTileSize(for: game), .wide)
        let wideLayout = ConsoleHomeView.layout(ids: store.settings.favoriteGameIds, store: store, columns: 8)
        XCTAssertEqual(wideLayout.items[2].span, 2)

        store.setHomeTileSize(.square, for: game)
        XCTAssertEqual(store.homeTileSize(for: game), .square)
        XCTAssertEqual(store.settings.homeTileSizes[catalogStableGameKey(game)], "square")

        // Sizes survive a round trip; an install from before this step has none.
        store.setHomeTileSize(.wide, for: game)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(store.settings))
        XCTAssertEqual(decoded.homeTileSizes, store.settings.homeTileSizes)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).homeTileSizes, [:])

        // Remove from Home, here or through the touch pin, forgets the size, as desktop does.
        store.removeFromHome(game)
        XCTAssertFalse(store.settings.favoriteGameIds.contains(game.id))
        XCTAssertNil(store.settings.homeTileSizes[catalogStableGameKey(game)])
        let other = OpenNOWStore.debugStorePreviewGames[1]
        store.setHomeTileSize(.wide, for: other)
        store.toggleFavorite(other)
        XCTAssertFalse(store.isFavorite(other))
        XCTAssertNil(store.settings.homeTileSizes[catalogStableGameKey(other)])
        store.toggleFavorite(other)
        XCTAssertEqual(store.settings.favoriteGameIds.last, other.id, "pinning again appends")
    }

    // MARK: Move mode

    func testMoveModeReordersFavourites() {
        let store = previewStore(pinned: 4)
        let ids = store.settings.favoriteGameIds
        let games = OpenNOWStore.debugStorePreviewGames
        let home = ConsoleHomeModel()
        home.columns = 2 // g0 g1 / g2 g3 / add

        home.openEditMenu(games[0])
        XCTAssertTrue(home.isEditing)
        home.beginMove(pinned: ids)
        XCTAssertFalse(home.isEditing, "Move tile closes the sheet")
        XCTAssertTrue(home.isMoving)

        XCTAssertTrue(home.handleMove(.move(.right), store: store))
        XCTAssertEqual(home.moveOrder, [ids[1], ids[0], ids[2], ids[3]])
        XCTAssertTrue(home.handleMove(.move(.down), store: store))
        XCTAssertEqual(home.moveOrder, [ids[1], ids[2], ids[3], ids[0]])
        XCTAssertTrue(home.handleMove(.move(.down), store: store), "the Add tile is not a place")
        XCTAssertEqual(home.moveOrder, [ids[1], ids[2], ids[3], ids[0]])
        XCTAssertEqual(store.settings.favoriteGameIds, ids, "nothing is saved before A")

        for button in [ConsoleControllerButton.x, .y, .lb, .rb, .menu, .view] {
            XCTAssertTrue(home.handleMove(.press(button), store: store), "held back while moving")
        }
        XCTAssertTrue(home.isMoving)

        XCTAssertTrue(home.handleMove(.press(.a), store: store))
        XCTAssertFalse(home.isMoving)
        XCTAssertEqual(store.settings.favoriteGameIds, [ids[1], ids[2], ids[3], ids[0]])
        XCTAssertFalse(home.handleMove(.press(.a), store: store), "A acts normally again")

        // B puts everything back.
        let saved = store.settings.favoriteGameIds
        home.openEditMenu(games[2])
        home.beginMove(pinned: saved)
        _ = home.handleMove(.move(.left), store: store)
        XCTAssertNotEqual(home.moveOrder, saved)
        XCTAssertTrue(home.handleMove(.press(.b), store: store))
        XCTAssertFalse(home.isMoving)
        XCTAssertEqual(store.settings.favoriteGameIds, saved)

        // Leaving Home drops an unplaced move.
        home.openEditMenu(games[2])
        home.beginMove(pinned: saved)
        home.reset()
        XCTAssertFalse(home.isMoving)
        XCTAssertNil(home.moveOrder)
    }

    func testHomeOrderKeepsEveryPinnedGame() {
        XCTAssertEqual(OpenNOWStore.normalizedHomeOrder(["b", "a", "b", "x"], pinned: ["a", "b", "c"]),
                       ["b", "a", "c"], "duplicates and unpinned ids dropped, left-out pins kept")
        // Pinned games the catalog does not know keep their place in the saved order.
        let layout = ConsoleHomeLayout(tiles: [.init(id: "a", wide: false), .init(id: "c", wide: false)], columns: 4)
        XCTAssertEqual(layout.reordered(["a", "gone", "c"], moving: "a", .right), ["gone", "c", "a"])
        XCTAssertNil(layout.reordered(["a", "gone", "c"], moving: "c", .right), "the Add tile is not a place")
    }

    // MARK: Hints

    func testHomeHintsMatchDesktopInEachState() {
        func check(_ state: ConsoleHomeHintState, _ left: [OpenNOWHint], _ right: [OpenNOWHint],
                   line: UInt = #line) {
            let hints = ConsoleShellView.hints(for: .home, controllerConnected: true, home: state)
            XCTAssertEqual(hints.left, left, line: line)
            XCTAssertEqual(hints.right, right, line: line)
        }
        check(.tile, [OpenNOWHint(.y, "Search")], [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")])
        check(.add, [OpenNOWHint(.y, "Search")], [OpenNOWHint(.a, "Add a game")])
        check(.move, [], [OpenNOWHint(.b, "Cancel"), OpenNOWHint(.a, "Place")])
        check(.editing, [], [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")])
        let hidden = ConsoleShellView.hints(for: .home, controllerConnected: false, home: .move)
        XCTAssertTrue(hidden.left.isEmpty && hidden.right.isEmpty)

        // The state follows the store, the focus and the model.
        let store = previewStore(pinned: 0)
        let navigator = ConsoleFocusNavigator()
        let home = ConsoleHomeModel()
        XCTAssertEqual(ConsoleHomeView.hintState(store: store, navigator: navigator, home: home), .add,
                       "nothing pinned: A Add a game")
        store.settings.favoriteGameIds = OpenNOWStore.debugStorePreviewGames.prefix(2).map(\.id)
        let games = OpenNOWStore.debugStorePreviewGames
        navigator.sync([frame(ConsoleHomeView.tileFocusID(games[0]), x: 0),
                        frame(ConsoleHomeView.tileFocusID(games[1]), x: 134),
                        frame(ConsoleHomeView.addFocusID, x: 268)], page: "home", pillHome: nil)
        XCTAssertEqual(ConsoleHomeView.hintState(store: store, navigator: navigator, home: home), .tile)
        XCTAssertEqual(ConsoleHomeView.selection(store: store, navigator: navigator), .game(games[0]))
        navigator.move(.right)
        navigator.move(.right)
        XCTAssertEqual(ConsoleHomeView.hintState(store: store, navigator: navigator, home: home), .add)
        home.openEditMenu(games[0])
        XCTAssertEqual(ConsoleHomeView.hintState(store: store, navigator: navigator, home: home), .editing)
        home.beginMove(pinned: store.settings.favoriteGameIds)
        XCTAssertEqual(ConsoleHomeView.hintState(store: store, navigator: navigator, home: home), .move)
    }

    // MARK: Side sheet focus

    private func frame(_ id: String, region: ConsoleFocusRegion = .page, x: CGFloat = 0, y: CGFloat = 0) -> ConsoleFocusFrame {
        ConsoleFocusFrame(id: id, region: region, rect: CGRect(x: x, y: y, width: 124, height: 124))
    }

    func testSideSheetHoldsFocusAndHandsItBack() {
        let navigator = ConsoleFocusNavigator()
        let page = [frame("a", x: 0), frame("b", x: 134)]
        let pill = [frame("pill.home", region: .pill, y: 600)]
        navigator.sync(page + pill, page: "home", pillHome: "pill.home")
        navigator.move(.right)
        XCTAssertEqual(navigator.focusedID, "b")

        let sheet = [frame("menu.move", region: .sheet, x: 800, y: 0), frame("menu.wide", region: .sheet, x: 800, y: 134),
                     frame("menu.remove", region: .sheet, x: 800, y: 268)]
        navigator.sync(page + pill + sheet, page: "home", pillHome: "pill.home")
        XCTAssertEqual(navigator.region, .sheet)
        XCTAssertEqual(navigator.focusedID, "menu.move", "the first option")
        XCTAssertEqual(navigator.parkedID, "b", "the tile underneath is parked")
        navigator.move(.down)
        navigator.move(.down)
        navigator.move(.down)
        XCTAssertEqual(navigator.focusedID, "menu.remove", "stops at the last option")
        navigator.move(.left)
        XCTAssertEqual(navigator.region, .sheet, "never leaves the sheet")

        var activated: [String] = []
        navigator.register("menu.remove", onActivate: { activated.append("remove") })
        navigator.activate()
        XCTAssertEqual(activated, ["remove"])

        // B closes it through the registered dismissal.
        var dismissed = false
        let token = navigator.setSheetDismiss { dismissed = true }
        XCTAssertTrue(navigator.dismissSheet())
        XCTAssertTrue(dismissed)
        navigator.clearSheetDismiss(token: token)
        XCTAssertFalse(navigator.dismissSheet(), "nothing left to close")

        // Told to close, focus returns at once, though the options are still sliding out.
        navigator.sheetPresentationChanged(false)
        XCTAssertEqual(navigator.region, .page)
        XCTAssertEqual(navigator.focusedID, "b")
        navigator.sync(page + pill + sheet, page: "home", pillHome: "pill.home")
        XCTAssertEqual(navigator.region, .page, "options on their way out do not take focus back")
        navigator.sync(page + pill, page: "home", pillHome: "pill.home")
        navigator.sync(page + pill + sheet, page: "home", pillHome: "pill.home")
        XCTAssertEqual(navigator.region, .sheet, "a sheet opened again takes focus")
    }

    func testRequestedFocusLandsOnceLaidOut() {
        let navigator = ConsoleFocusNavigator()
        navigator.sync([frame("a", x: 0), frame("b", x: 134)], page: "home", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, "a")
        navigator.requestFocus("c")
        XCTAssertEqual(navigator.focusedID, "a", "not laid out yet")
        navigator.sync([frame("a", x: 0), frame("b", x: 134), frame("c", x: 268)], page: "home", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, "c")

        // Under a sheet, the requested item is parked and takes focus when the sheet goes.
        let sheet = [frame("menu.remove", region: .sheet, x: 800)]
        navigator.sync([frame("a", x: 0), frame("b", x: 134), frame("c", x: 268)] + sheet, page: "home", pillHome: nil)
        XCTAssertEqual(navigator.region, .sheet)
        navigator.requestFocus("b")
        XCTAssertEqual(navigator.parkedID, "b")
        navigator.sync([frame("a", x: 0), frame("b", x: 134)], page: "home", pillHome: nil)
        XCTAssertEqual(navigator.region, .page)
        XCTAssertEqual(navigator.focusedID, "b")
    }

    // MARK: Rendering

    func testConsoleHomeRendersWithSheetAndEmptyState() throws {
        let store = previewStore()
        store.setHomeTileSize(.wide, for: OpenNOWStore.debugStorePreviewGames[0])
        let home = ConsoleHomeModel()
        let navigator = ConsoleFocusNavigator()
        func render() -> CGSize {
            let view = ConsoleShellView(page: .constant(.home), controllers: ConsoleControllerStatus(preview: true),
                                        navigator: navigator, home: home, onTouchMode: {})
                .environmentObject(store)
                .environmentObject(CatalogControllerShortcutCoordinator())
                .openNowTheme(store.settings)
            let host = UIHostingController(rootView: view)
            host.view.frame = CGRect(x: 0, y: 0, width: 1_180, height: 820)
            host.view.layoutIfNeeded()
            return host.view.bounds.size
        }
        XCTAssertEqual(render().width, 1_180)
        home.openEditMenu(OpenNOWStore.debugStorePreviewGames[0])
        XCTAssertEqual(render().width, 1_180)
        home.closeEditMenu()
        store.settings.favoriteGameIds = []
        XCTAssertEqual(render().width, 1_180)
    }
}
