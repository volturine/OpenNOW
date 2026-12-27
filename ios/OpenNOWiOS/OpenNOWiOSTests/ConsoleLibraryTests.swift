import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3e: console Library and Store: the grid moves, the controller map and hints, the Filter &
/// sort sheet and its pill, and both pages rendering in the shell.
@MainActor
final class ConsoleLibraryTests: XCTestCase {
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

    private func previewStore() -> OpenNOWStore {
        let store = OpenNOWStore()
        store.installDebugLibraryPreview()
        store.settings.favoriteGameIds = [OpenNOWStore.debugStorePreviewGames[3].id]
        return store
    }

    /// Waits for the library's games to be worked out (off the main thread).
    private func settle(_ library: ConsoleLibraryModel, store: OpenNOWStore) async {
        library.update(store: store)
        for _ in 0..<200 where library.presentation.isUpdating {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(library.presentation.isUpdating)
    }

    private func frame(_ id: String, region: ConsoleFocusRegion = .page, x: CGFloat = 0, y: CGFloat = 0) -> ConsoleFocusFrame {
        ConsoleFocusFrame(id: id, region: region, rect: CGRect(x: x, y: y, width: 109, height: 164))
    }

    // MARK: Grid moves

    func testGridMovesFollowDesktop() {
        func target(_ index: Int, _ direction: ConsoleDirection, count: Int = 10, columns: Int = 4) -> Int? {
            ConsolePosterGridModel.target(from: index, count: count, columns: columns, direction)
        }
        // 10 posters in 4 columns: rows 0–3, 4–7, 8–9.
        XCTAssertEqual(target(1, .right), 2)
        XCTAssertNil(target(3, .right), "the row's end")
        XCTAssertNil(target(4, .left), "the row's start")
        XCTAssertNil(target(9, .right), "the last poster")
        XCTAssertEqual(target(5, .up), 1)
        XCTAssertNil(target(2, .up), "up from the first row leaves the grid")
        XCTAssertEqual(target(1, .down), 5)
        XCTAssertEqual(target(6, .down), 9, "down onto a shorter last row lands on its last poster")
        XCTAssertNil(target(8, .down), "down from the last row leaves the grid")
        XCTAssertNil(target(0, .down, count: 0))
        XCTAssertEqual(target(0, .down, count: 3, columns: 1), 1)
    }

    func testGridMoveReachesPostersNotBuiltYet() {
        let navigator = ConsoleFocusNavigator()
        let grid = ConsolePosterGridModel()
        grid.columns = 2
        let ids = (0..<6).map { "library.game.\($0)" }
        // Only the first two rows are built.
        navigator.sync([frame(ids[0], x: 0), frame(ids[1], x: 120),
                        frame(ids[2], x: 0, y: 188), frame(ids[3], x: 120, y: 188)], page: "library", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, ids[0])
        XCTAssertTrue(grid.move(.down, ids: ids, navigator: navigator))
        XCTAssertEqual(navigator.focusedID, ids[2])
        XCTAssertNil(grid.scrollRequest, "a built poster needs no scroll request")
        XCTAssertTrue(grid.move(.down, ids: ids, navigator: navigator))
        XCTAssertEqual(grid.scrollRequest?.id, ids[4], "the grid is asked to build and show the next row")
        XCTAssertEqual(navigator.focusedID, ids[2], "focus waits until it is laid out")
        navigator.sync([frame(ids[2], x: 0, y: 188), frame(ids[3], x: 120, y: 188),
                        frame(ids[4], x: 0, y: 376), frame(ids[5], x: 120, y: 376)], page: "library", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, ids[4])
        XCTAssertFalse(grid.move(.down, ids: ids, navigator: navigator), "past the last row: the navigator moves")
        XCTAssertTrue(grid.move(.left, ids: ids, navigator: navigator), "the row's start holds focus")
        XCTAssertEqual(navigator.focusedID, ids[4])
        XCTAssertFalse(grid.move(.down, ids: ["search"], navigator: navigator), "not on a poster")
    }

    // MARK: Controller map and hints

    func testLibraryAndStoreHintsMatchDesktop() {
        func hints(_ page: ConsolePage, _ state: ConsoleGridHintState) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
            ConsoleShellView.hints(for: page, controllerConnected: true, grid: state)
        }
        XCTAssertEqual(hints(.library, .game(pinned: false)).left, [OpenNOWHint(.view, "Search")])
        XCTAssertEqual(hints(.library, .game(pinned: false)).right,
                       [OpenNOWHint(.y, "Add to favourites"), OpenNOWHint(.a, "Details")])
        XCTAssertEqual(hints(.library, .game(pinned: true)).right,
                       [OpenNOWHint(.y, "Remove from favourites"), OpenNOWHint(.a, "Details")])
        XCTAssertEqual(hints(.library, .none).right, [], "no game, no Y or A")
        XCTAssertEqual(hints(.library, .searching).right, [OpenNOWHint(.a, "Done")])
        XCTAssertEqual(hints(.store, .game(pinned: false)).left, [OpenNOWHint(.b, "Back")])
        XCTAssertEqual(hints(.store, .game(pinned: false)).right, [OpenNOWHint(.a, "Details")])
        XCTAssertEqual(hints(.store, .error).right, [OpenNOWHint(.a, "Try again")])
        let hidden = ConsoleShellView.hints(for: .library, controllerConnected: false, grid: .game(pinned: true))
        XCTAssertTrue(hidden.left.isEmpty && hidden.right.isEmpty)
    }

    func testLibraryPosterMapsADetailsXDetailsAndYPin() {
        // The registrations ConsoleLibraryView makes for a poster: A and X open details, Y pins.
        let navigator = ConsoleFocusNavigator()
        var opened = 0
        var pinned = 0
        navigator.register("library.game.a", onActivate: { opened += 1 }, onContext: { opened += 1 },
                           onSecondary: { pinned += 1 })
        navigator.register(ConsoleLibraryModel.filterFocusID, onActivate: {})
        navigator.sync([frame("library.game.a", y: 200), frame(ConsoleLibraryModel.filterFocusID)],
                       page: "library", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, ConsoleLibraryModel.filterFocusID)
        XCTAssertFalse(navigator.secondary(), "Y does nothing on the pill")
        navigator.move(.down)
        navigator.activate()
        XCTAssertTrue(navigator.context())
        XCTAssertTrue(navigator.secondary())
        XCTAssertEqual(opened, 2)
        XCTAssertEqual(pinned, 1)
    }

    func testLibraryModelTracksTheFocusedGameAndSearch() async {
        let store = previewStore()
        let library = ConsoleLibraryModel()
        await settle(library, store: store)
        let games = library.games
        XCTAssertEqual(games.count, OpenNOWStore.debugStorePreviewGames.count)
        XCTAssertEqual(library.selectedGame, games.first, "the first game before focus moves")
        library.noteFocus(ConsoleLibraryModel.searchFocusID)
        XCTAssertEqual(library.selectedGame, games.first, "the search capsule does not change it")
        library.noteFocus(ConsoleLibraryModel.posterID(games[3]))
        XCTAssertEqual(library.selectedGame, games[3])
        XCTAssertEqual(library.hintState(store: store), .game(pinned: store.isFavorite(games[3])))

        let navigator = ConsoleFocusNavigator()
        library.beginSearch()
        XCTAssertEqual(library.hintState(store: store), .searching)
        library.endSearch(navigator: navigator)
        XCTAssertFalse(library.isSearching)
        library.openFilters()
        library.beginSearch()
        XCTAssertFalse(library.isSearching, "no search while the sheet is open")
    }

    // MARK: Filter & sort

    func testFilterSheetSectionsOptionsAndReset() async {
        let store = previewStore()
        let library = ConsoleLibraryModel()
        await settle(library, store: store)
        XCTAssertEqual(ConsoleLibraryModel.FilterSection.allCases.map(\.title), ["Sort", "Store", "Genre", "Show"])
        XCTAssertEqual(library.filterSummary, "All stores · All genres · Recently Played")
        XCTAssertEqual(library.options(.show).map(\.label), ["All library games", "Favourites"])
        XCTAssertEqual(library.options(.genre).map(\.label), ["All genres", "Action", "Adventure"])
        XCTAssertFalse(library.canReset)

        // Levels: B goes back to the sections, then the sheet closes.
        let navigator = ConsoleFocusNavigator()
        library.openFilters()
        XCTAssertTrue(library.isFilterOpen)
        XCTAssertFalse(library.back(navigator: navigator), "at the sections B closes the sheet")
        library.openSection(.genre, navigator: navigator)
        XCTAssertEqual(library.filterSection, .genre)
        XCTAssertTrue(library.back(navigator: navigator))
        XCTAssertNil(library.filterSection)

        // Choosing applies at once and narrows the grid behind the sheet.
        library.noteFocus(ConsoleLibraryModel.posterID(library.games[1]))
        library.choose(.genre, "Action")
        library.choose(.show, "favourites")
        library.choose(.sort, LibraryOrder.title.rawValue)
        await settle(library, store: store)
        XCTAssertEqual(library.filterSummary, "Favourites · All stores · Action · Title")
        XCTAssertEqual(library.games.map(\.id), [], "no pinned Action game")
        library.choose(.genre, ConsoleLibraryModel.allOptionID)
        await settle(library, store: store)
        XCTAssertEqual(library.games.map(\.id), store.settings.favoriteGameIds)
        XCTAssertEqual(library.selectedGame, library.games.first, "the grid starts again at its first game")
        XCTAssertTrue(library.canReset)

        library.criteria.query = "Night"
        library.resetFilters()
        XCTAssertEqual(library.criteria, {
            var criteria = LibraryScreenCriteria()
            criteria.query = "Night"
            return criteria
        }(), "Reset all keeps the search, as on desktop")
        library.closeFilters()
        XCTAssertFalse(library.isFilterOpen)
    }

    func testSheetFocusRequestsAndBackLevels() {
        let navigator = ConsoleFocusNavigator()
        let page = [frame(ConsoleLibraryModel.filterFocusID)]
        navigator.sync(page, page: "library", pillHome: nil)
        let sections = ConsoleLibraryModel.FilterSection.allCases.enumerated().map {
            frame($0.element.focusID, region: .sheet, x: 800, y: CGFloat($0.offset) * 60)
        }
        navigator.sync(page + sections, page: "library", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, ConsoleLibraryModel.FilterSection.sort.focusID)
        XCTAssertEqual(navigator.parkedID, ConsoleLibraryModel.filterFocusID, "the pill is parked under the sheet")

        // The sheet shows Genre's options: focus lands on the current one once it is laid out.
        let current = ConsoleLibraryModel.optionFocusID(.genre, "Action")
        navigator.requestSheetFocus(current)
        let options = [ConsoleLibraryModel.sheetBackFocusID, ConsoleLibraryModel.optionFocusID(.genre, "__all"), current]
            .enumerated().map { frame($0.element, region: .sheet, x: 800, y: CGFloat($0.offset) * 60) }
        navigator.sync(page + options, page: "library", pillHome: nil)
        XCTAssertEqual(navigator.focusedID, current)

        // B goes back a level when the sheet has one; otherwise it closes.
        var back = true
        var closed = false
        navigator.setSheetDismiss {
            if back { back = false; return }
            closed = true
        }
        XCTAssertTrue(navigator.dismissSheet())
        XCTAssertFalse(closed)
        XCTAssertTrue(navigator.dismissSheet())
        XCTAssertTrue(closed)
    }

    func testSheetKeepsFocusWhenTheFocusedRowGoes() {
        let navigator = ConsoleFocusNavigator()
        let page = [frame(ConsoleLibraryModel.filterFocusID)]
        let sections = ConsoleLibraryModel.FilterSection.allCases.map(\.focusID) + [ConsoleLibraryModel.sheetResetFocusID]
        func rows(_ ids: [String]) -> [ConsoleFocusFrame] {
            ids.enumerated().map { frame($0.element, region: .sheet, x: 800, y: CGFloat($0.offset) * 60) }
        }
        navigator.sync(page, page: "library", pillHome: nil)
        navigator.sync(page + rows(sections), page: "library", pillHome: nil)
        navigator.requestSheetFocus(ConsoleLibraryModel.sheetResetFocusID)
        XCTAssertEqual(navigator.focusedID, ConsoleLibraryModel.sheetResetFocusID)
        // Reset all leaves nothing to reset, so its row goes: the sheet keeps a focused row.
        navigator.sync(page + rows(Array(sections.dropLast())), page: "library", pillHome: nil)
        XCTAssertEqual(navigator.region, .sheet)
        XCTAssertEqual(navigator.focusedID, ConsoleLibraryModel.FilterSection.sort.focusID)
    }

    func testUnpinningUnderFavouritesFocusesThePosterThatTakesItsPlace() async {
        XCTAssertEqual(ConsoleLibraryModel.neighbour(of: "b", in: ["a", "b", "c"]), "c")
        XCTAssertEqual(ConsoleLibraryModel.neighbour(of: "c", in: ["a", "b", "c"]), "b", "the last falls back")
        XCTAssertNil(ConsoleLibraryModel.neighbour(of: "a", in: ["a"]))

        let store = previewStore()
        let games = OpenNOWStore.debugStorePreviewGames
        store.settings.favoriteGameIds = [games[1].id, games[3].id, games[5].id]
        let library = ConsoleLibraryModel()
        library.choose(.show, "favourites")
        await settle(library, store: store)
        let ids = library.posterIDs
        XCTAssertEqual(ids.count, 3)
        let navigator = ConsoleFocusNavigator()
        navigator.sync(ids.enumerated().map { frame($0.element, x: CGFloat($0.offset) * 120) },
                       page: "library", pillHome: nil)
        navigator.requestFocus(ids[1])
        let removed = library.games[1]
        library.focusPastUnpinned(removed, store: store, navigator: navigator)
        XCTAssertEqual(navigator.focusedID, ids[2], "the poster that moves into its place")

        // Under All library games the poster stays, and so does focus.
        library.choose(.show, ConsoleLibraryModel.allOptionID)
        navigator.requestFocus(ids[1])
        library.focusPastUnpinned(removed, store: store, navigator: navigator)
        XCTAssertEqual(navigator.focusedID, ids[1])
    }

    func testFilterPillTruncatesItsSummary() {
        let summary = "Favourites · Ubisoft Connect · Massively Multiplayer Online · Recently Played"
        for metrics in [ConsoleMetrics.pad, .phone] {
            let pill = ConsoleFilterPill(summary: summary) {}
                .environment(\.openNowTheme, .standard)
                .environment(\.openNowConsoleMetrics, metrics)
            let host = UIHostingController(rootView: pill)
            let wide = host.sizeThatFits(in: CGSize(width: 2_000, height: 200))
            let narrow = host.sizeThatFits(in: CGSize(width: 240, height: 200))
            XCTAssertGreaterThan(wide.width, 240, "the summary needs more room than 240 pt")
            XCTAssertLessThanOrEqual(narrow.width, 240, "it truncates inside the width it is offered")
            XCTAssertGreaterThanOrEqual(narrow.height, OpenNOWSpacing.hitTarget)
        }
    }

    // MARK: Store

    func testStoreListsTheWholeCatalogInTitleOrder() {
        let store = previewStore()
        store.searchText = "Night"
        let model = ConsoleStoreModel()
        let games = model.games(store: store)
        XCTAssertEqual(games.map(\.title), OpenNOWStore.debugStorePreviewGames.map(\.title).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }, "touch Store's search does not narrow the console Store")
        XCTAssertEqual(model.selectedGame(store: store), games.first)
        model.noteFocus(ConsoleStoreModel.posterID(games[2]))
        XCTAssertEqual(model.selectedGame(store: store), games[2])
        XCTAssertEqual(model.hintState(store: store), .game(pinned: false))
        XCTAssertEqual(OpenNOWConsoleStores.stores(for: games[0]).map { $0.uppercased() }, ["STEAM", "EPIC"])
    }

    // MARK: Rendering

    func testLibraryAndStoreRenderInTheShell() async throws {
        let store = previewStore()
        let library = ConsoleLibraryModel()
        await settle(library, store: store)
        let storePage = ConsoleStoreModel()
        for metrics in [CGSize(width: 1_180, height: 820), CGSize(width: 874, height: 402)] {
            for page in [ConsolePage.library, .store] {
                let view = ConsoleShellView(page: .constant(page), controllers: ConsoleControllerStatus(preview: true),
                                            navigator: ConsoleFocusNavigator(), home: ConsoleHomeModel(),
                                            library: library, storePage: storePage, onTouchMode: {})
                    .environmentObject(store)
                    .environmentObject(CatalogControllerShortcutCoordinator())
                    .openNowTheme(store.settings)
                let host = UIHostingController(rootView: view)
                host.view.frame = CGRect(origin: .zero, size: metrics)
                host.view.layoutIfNeeded()
                XCTAssertEqual(host.view.bounds.size, metrics)
            }
        }
        library.openFilters()
        library.openSection(.store, navigator: ConsoleFocusNavigator())
        let view = ConsoleShellView(page: .constant(.library), controllers: ConsoleControllerStatus(preview: true),
                                    navigator: ConsoleFocusNavigator(), home: ConsoleHomeModel(),
                                    library: library, storePage: storePage, onTouchMode: {})
            .environmentObject(store)
            .environmentObject(CatalogControllerShortcutCoordinator())
            .openNowTheme(store.settings)
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 1_180, height: 820)
        host.view.layoutIfNeeded()
        XCTAssertEqual(host.view.bounds.width, 1_180)
    }
}
