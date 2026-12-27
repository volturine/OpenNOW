import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3f: console Details: the PLAY ON chips and the launcher Play uses, the controller map and
/// hints, Library options and the store choice sheets, and the page rendering in the shell.
@MainActor
final class ConsoleDetailsTests: XCTestCase {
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
        store.settings.favoriteGameIds = []
        store.settings.defaultGameVariantIds = [:]
        return store
    }

    /// The first preview game: owned on Steam, not in the Epic library.
    private var game: CloudGame { OpenNOWStore.debugStorePreviewGames[0] }

    /// A preview-like game with the given launch targets.
    private func game(options: [GameLaunchOption], appID: String?) -> CloudGame {
        CloudGame(id: "details-test", title: "Details Test", genre: "Action", platform: "STEAM",
                  icon: "gamecontroller.fill", imageUrl: nil, boxArtUrl: nil, heroImageUrl: nil, tvBannerUrl: nil,
                  launchAppId: appID, launchOptions: options, uuid: nil, summary: nil, longDescription: nil,
                  publisher: nil, developer: nil, releaseDate: nil, featureLabels: nil, tags: nil,
                  stores: options.map(\.storefront), playType: nil, membershipTierLabel: nil,
                  catalogSectionId: nil, catalogSectionTitle: nil, contentRatings: nil, screenshotUrls: nil)
    }

    private func option(_ store: String, _ appID: String) -> GameLaunchOption {
        GameLaunchOption(storefront: store, appId: appID, supportedControls: nil, libraryStatus: "NOT_OWNED")
    }

    // MARK: PLAY ON

    func testPlayOnChipsAndTheLauncherPlayUses() {
        let store = previewStore()
        let details = ConsoleDetailsModel()
        details.show(game, from: .library, store: store)
        XCTAssertEqual(details.returnPage, .library)
        XCTAssertEqual(details.currentOption(store: store)?.storefront, "STEAM", "the owned store first")
        let chips = details.chips(store: store)
        XCTAssertEqual(chips.options.map(\.storefront), ["STEAM", "EPIC"])
        XCTAssertFalse(chips.showsMore)
        XCTAssertEqual(details.ownership(chips.options[0], store: store), .owned)
        XCTAssertEqual(details.ownership(chips.options[1], store: store), .notInLibrary)

        details.select(chips.options[1])
        XCTAssertEqual(details.currentOption(store: store)?.storefront, "EPIC")

        // The account's choice wins over the first owned store when Details opens.
        var owned = game
        owned = AccountLibraryChange.addOwned(appID: game.favoriteID, variantID: chips.options[1].appId).applied(to: owned)
        owned = AccountLibraryChange.selectOwned(appID: game.favoriteID, variantID: chips.options[1].appId).applied(to: owned)
        store.installDebugAccount(AccountLibraryTests.session(), games: [owned])
        details.show(game, from: .home, store: store)
        XCTAssertEqual(details.currentOption(store: store)?.storefront, "EPIC")
        XCTAssertEqual(details.returnPage, .home)
    }

    func testMoreThanFourStoresShowTheChosenOneAndAllStores() {
        let store = previewStore()
        let many = game(options: ["STEAM", "EPIC", "XBOX", "GOG", "UBISOFT"].enumerated().map {
            option($0.element, "\(900 + $0.offset)")
        }, appID: "900")
        let details = ConsoleDetailsModel()
        details.show(many, from: .store, store: store)
        details.select(many.launchOptions[3])
        let chips = details.chips(store: store)
        XCTAssertEqual(chips.options.map(\.storefront), ["GOG"], "the chosen store only, as desktop")
        XCTAssertTrue(chips.showsMore)

        // Choose a store: it becomes Play's and the sheet closes.
        let navigator = ConsoleFocusNavigator()
        details.openStores(navigator: navigator, store: store)
        XCTAssertEqual(details.sheet, .stores)
        details.chooseStore(many.launchOptions[1])
        XCTAssertNil(details.sheet)
        XCTAssertEqual(details.currentOption(store: store)?.storefront, "EPIC")
    }

    // MARK: Controller map

    func testHintsFollowDesktopsDetailsMap() {
        XCTAssertEqual(ConsolePage.detailsHints(pinned: false, canPlay: true).left,
                       [OpenNOWHint(.b, "Back"), OpenNOWHint(.x, "Stream settings")])
        XCTAssertEqual(ConsolePage.detailsHints(pinned: false, canPlay: true).right,
                       [OpenNOWHint(.y, "Add to favourites"), OpenNOWHint(.a, "Play")])
        XCTAssertEqual(ConsolePage.detailsHints(pinned: true, canPlay: true).right,
                       [OpenNOWHint(.y, "Remove from favourites"), OpenNOWHint(.a, "Play")])
        XCTAssertEqual(ConsolePage.detailsHints(pinned: false, canPlay: false).right, [OpenNOWHint(.y, "Add to favourites")])
        let shown = ConsoleShellView.hints(for: .details, controllerConnected: true, details: (true, true))
        XCTAssertEqual(shown.right.first, OpenNOWHint(.y, "Remove from favourites"))
        XCTAssertTrue(ConsoleShellView.hints(for: .details, controllerConnected: false).right.isEmpty)
    }

    func testPlayAsksForALaunchOnTheChosenStore() {
        let store = previewStore()
        let details = ConsoleDetailsModel()
        details.show(game, from: .home, store: store)
        XCTAssertTrue(details.canPlay(store: store))
        XCTAssertFalse(details.holdsControllerInput)
        let epic = store.launchOptions(for: game)[1]
        details.select(epic)
        details.play(store: store)
        XCTAssertEqual(details.launchRequest, GameLaunchRequest(game: game, launchOption: epic))
        XCTAssertTrue(details.holdsControllerInput, "the server picker takes the controller")

        let noTargets = game(options: [], appID: nil)
        let empty = ConsoleDetailsModel()
        empty.show(noTargets, from: .home, store: store)
        XCTAssertFalse(empty.canPlay(store: store))
        empty.play(store: store)
        XCTAssertNil(empty.launchRequest)
    }

    func testYPinsAndUnpins() {
        let store = previewStore()
        let details = ConsoleDetailsModel()
        details.show(game, from: .home, store: store)
        details.togglePin(store: store)
        XCTAssertTrue(store.isFavorite(game))
        details.togglePin(store: store)
        XCTAssertFalse(store.isFavorite(game))
    }

    // MARK: Library options

    func testLibraryOptionsAreTheTouchMenusActions() {
        let store = previewStore()
        store.installDebugAccount(AccountLibraryTests.session(), games: [game])
        store.accountLibrary.change = { _, _ in }
        let details = ConsoleDetailsModel()
        details.show(game, from: .home, store: store)
        let options = details.libraryOptions(store: store)
        XCTAssertEqual(options.map(\.title), ["Share", "Set as Default Launcher", "View on Steam", "Copy App ID"])
        XCTAssertFalse(options.contains(.removeAddedGame), "only a game added by hand can be removed")

        let navigator = ConsoleFocusNavigator()
        details.openOptions(navigator: navigator)
        XCTAssertEqual(details.sheet, .options)
        details.run(.setDefaultLauncher(store: "Steam"), store: store, navigator: navigator) { _ in }
        XCTAssertNil(details.sheet, "an action closes the sheet")
        XCTAssertEqual(details.status, "Default launcher set")
        XCTAssertEqual(store.defaultLaunchOption(for: game)?.storefront, "STEAM")
        XCTAssertFalse(details.libraryOptions(store: store).contains(.setDefaultLauncher(store: "Steam")),
                       "the account already plays it there")

        var opened: URL?
        details.openOptions(navigator: navigator)
        details.run(.viewOnStore(name: "Steam", url: URL(string: "https://store.steampowered.com/app/714010")!),
                    store: store, navigator: navigator) { opened = $0 }
        XCTAssertEqual(opened?.host, "store.steampowered.com")
        XCTAssertNil(details.sheet)
    }

    func testRemovingAnAddedGameAsksFirstAndBGoesBack() {
        let store = previewStore()
        let details = ConsoleDetailsModel()
        details.show(game, from: .library, store: store)
        let navigator = ConsoleFocusNavigator()
        details.openOptions(navigator: navigator)
        details.run(.removeAddedGame, store: store, navigator: navigator) { _ in }
        XCTAssertEqual(details.sheet, .confirmRemove)
        XCTAssertTrue(details.back(navigator: navigator), "B goes back to Library options")
        XCTAssertEqual(details.sheet, .options)
        XCTAssertFalse(details.back(navigator: navigator), "then B closes the sheet")
        XCTAssertFalse(details.confirmRemove(store: store), "nothing added by hand to remove")

        details.leave()
        XCTAssertNil(details.sheet)
        XCTAssertNil(details.status)
    }

    // MARK: Rendering

    func testDetailsRenderInTheShell() {
        let store = previewStore()
        let details = ConsoleDetailsModel()
        details.show(game, from: .home, store: store)
        for size in [CGSize(width: 1_376, height: 1_032), CGSize(width: 874, height: 402)] {
            for sheet in [false, true] {
                let navigator = ConsoleFocusNavigator()
                if sheet { details.openOptions(navigator: navigator) } else { details.closeSheet() }
                let view = ConsoleShellView(page: .constant(.details), controllers: ConsoleControllerStatus(preview: true),
                                            navigator: navigator, home: ConsoleHomeModel(),
                                            details: details, onTouchMode: {})
                    .environmentObject(store)
                    .environmentObject(CatalogControllerShortcutCoordinator())
                    .openNowTheme(store.settings)
                let host = UIHostingController(rootView: view)
                host.view.frame = CGRect(origin: .zero, size: size)
                host.view.layoutIfNeeded()
                XCTAssertEqual(host.view.bounds.size, size)
            }
        }
    }
}
