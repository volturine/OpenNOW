import XCTest
@testable import OpenNOWiOS

/// Favourites, the default store and hand-added games live on the GeForce NOW account.
@MainActor
final class AccountLibraryTests: XCTestCase {
    private static let settingsKey = "OpenNOW.iOS.settings"
    private var savedSettings: Data?

    override func setUp() {
        super.setUp()
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        UserDefaults.standard.removeObject(forKey: Self.settingsKey)
    }

    override func tearDown() {
        if let savedSettings {
            UserDefaults.standard.set(savedSettings, forKey: Self.settingsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.settingsKey)
        }
        super.tearDown()
    }

    nonisolated static func session(user: String = "account-test") -> AuthSession {
        AuthSession(
            provider: LoginProvider(idpId: "idp", code: "NVIDIA", displayName: "NVIDIA",
                                    streamingServiceUrl: "https://example.invalid", priority: 0),
            tokens: AuthTokens(accessToken: "test", refreshToken: nil, idToken: nil,
                               expiresAt: Date.distantFuture.timeIntervalSince1970, clientToken: nil,
                               clientTokenExpiresAt: nil),
            user: UserProfile(userId: user, displayName: "Test", email: nil, membershipTier: "FREE")
        )
    }

    /// The account as NVIDIA keeps it.
    @MainActor private final class Account {
        var favorites: [String] = []
        var changes: [AccountLibraryChange] = []
        var failure: Error?
        /// Holds answers back until the test lets them through.
        var gate: CheckedContinuation<Void, Never>?
        var holdsAnswers = false

        func service() -> AccountLibraryService {
            AccountLibraryService(favorites: { @MainActor _, _ in self.favorites }, change: { @MainActor change, _ in
                self.changes.append(change)
                if self.holdsAnswers { await withCheckedContinuation { self.gate = $0 } }
                if let failure = self.failure { throw failure }
                switch change {
                case .addFavorite(let id): self.favorites.append(id)
                case .removeFavorite(let id): self.favorites.removeAll { $0 == id }
                default: break
                }
            })
        }
    }

    private var games: [CloudGame] { OpenNOWStore.debugStorePreviewGames }

    private func makeStore(_ account: Account, pins: [String] = [], favoritesAccount: String = "idp:account-test",
                           games: [CloudGame]? = nil) -> OpenNOWStore {
        let store = OpenNOWStore()
        store.settings.favoriteGameIds = pins
        store.settings.favoritesAccount = favoritesAccount
        store.settings.homeTileSizes = [:]
        store.settings.defaultGameVariantIds = [:]
        store.installDebugAccount(Self.session(), games: games ?? self.games)
        store.accountLibrary = account.service()
        return store
    }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                      until condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("timed out: \(what)", file: file, line: line)
    }

    private func settle(_ store: OpenNOWStore) async {
        await wait("favourites settle") {
            store.accountFavorites.writes.isEmpty && !store.accountFavorites.isReading
        }
    }

    // MARK: Favourites

    func testAnotherDevicesFavouritesArriveAndKeepTheHomeOrder() async {
        let account = Account()
        account.favorites = ["debug-store-1", "debug-store-2", "debug-store-4"]
        let store = makeStore(account, pins: ["debug-store-2", "debug-store-5", "debug-store-1"])
        store.debugReadFavoriteFlags(games)
        store.refreshFavorites()
        await settle(store)
        XCTAssertEqual(store.settings.favoriteGameIds, ["debug-store-2", "debug-store-1", "debug-store-4"])
        XCTAssertTrue(account.changes.isEmpty, "reading changes nothing on the account")
    }

    func testAFavouriteIsSentToTheAccountAndUndoneWhenRefused() async {
        let account = Account()
        let store = makeStore(account, pins: ["debug-store-0", "debug-store-1"])
        account.favorites = ["debug-store-0", "debug-store-1"]
        store.toggleFavorite(games[2])
        XCTAssertTrue(store.isFavorite(games[2]), "the star does not wait for the account")
        await settle(store)
        XCTAssertEqual(account.changes, [.addFavorite(appID: "debug-store-2")])

        account.failure = URLError(.notConnectedToInternet)
        store.setHomeTileSize(.wide, for: games[0])
        store.toggleFavorite(games[0])
        XCTAssertFalse(store.isFavorite(games[0]))
        await settle(store)
        XCTAssertEqual(store.settings.favoriteGameIds, ["debug-store-0", "debug-store-1", "debug-store-2"],
                       "back in its place")
        XCTAssertEqual(store.homeTileSize(for: games[0]), .wide)
        XCTAssertNotNil(store.accountChangeError)
    }

    func testQuickChangesSendOnlyTheLastOne() async {
        let account = Account()
        account.holdsAnswers = true
        let store = makeStore(account)
        for _ in 0..<4 { store.toggleFavorite(games[0]) }
        await wait("first change") { account.gate != nil }
        account.holdsAnswers = false
        account.gate?.resume()
        await settle(store)
        XCTAssertEqual(account.changes, [.addFavorite(appID: "debug-store-0"), .removeFavorite(appID: "debug-store-0")])
        XCTAssertFalse(store.isFavorite(games[0]))
    }

    func testPinsFromEarlierVersionsMoveToTheAccountOnce() async {
        let account = Account()
        account.favorites = ["debug-store-3"]
        let store = makeStore(account, pins: ["debug-store-1", "debug-store-3", "added:STEAM:1"], favoritesAccount: "")
        store.refreshFavorites()
        await settle(store)
        XCTAssertTrue(account.changes.isEmpty, "the catalog has not said yet which are favourites")
        var flagged = games
        flagged[4].favorited = true
        account.holdsAnswers = true
        store.toggleFavorite(games[5])
        await wait("star on its way") { account.gate != nil }
        store.debugReadFavoriteFlags(flagged)
        XCTAssertTrue(store.isFavorite(games[1]), "a star on its way does not lose the pins")
        account.holdsAnswers = false
        account.gate?.resume()
        await settle(store)
        XCTAssertEqual(account.changes, [.addFavorite(appID: "debug-store-5"), .addFavorite(appID: "debug-store-1")])
        XCTAssertEqual(store.settings.favoriteGameIds,
                       ["debug-store-1", "debug-store-3", "added:STEAM:1", "debug-store-5", "debug-store-4"])
        XCTAssertEqual(store.settings.favoritesAccount, "idp:account-test")

        account.favorites = ["debug-store-3"]
        store.refreshFavorites()
        await settle(store)
        XCTAssertFalse(store.isFavorite(games[1]), "removed on another device, not added again")
        XCTAssertEqual(account.changes.count, 2)
    }

    func testAHandAddedPinWithACatalogIDMovesToo() async throws {
        let account = Account()
        let store = makeStore(account, pins: ["added:STEAM:1", "added:STEAM:2"], favoritesAccount: "")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(games[0])) as? [String: Any])
        json["id"] = "added:STEAM:1"
        json["uuid"] = "catalog-id"
        let added = try JSONDecoder().decode(CloudGame.self, from: JSONSerialization.data(withJSONObject: json))
        store.addImportedGame(added)
        defer { store.removeImportedGame(added) }
        store.debugReadFavoriteFlags(games)
        store.refreshFavorites()
        await settle(store)
        XCTAssertEqual(account.changes, [.addFavorite(appID: "catalog-id")])
        XCTAssertEqual(store.settings.favoriteGameIds, ["catalog-id", "added:STEAM:2"])
        XCTAssertTrue(store.isFavorite(added))
    }

    func testAPinIsKeptWithoutAnAnswerAndDroppedWhenRefused() async {
        let account = Account()
        account.failure = URLError(.timedOut)
        let store = makeStore(account, pins: ["debug-store-1", "debug-store-2"], favoritesAccount: "")
        store.refreshFavorites()
        await settle(store)
        store.debugReadFavoriteFlags(games)
        await settle(store)
        XCTAssertEqual(account.changes.count, 1, "the rest wait for the next refresh")
        XCTAssertEqual(store.settings.favoriteGameIds, ["debug-store-1", "debug-store-2"])
        XCTAssertEqual(store.settings.favoritesAccount, "moving:idp:account-test")

        // One pin that keeps failing holds back neither the other pins nor the account's own list.
        account.failure = NSError(domain: "OpenNOW.AccountLibrary", code: 200)
        account.favorites = ["debug-store-4"]
        store.debugReadFavoriteFlags(games)
        await settle(store)
        XCTAssertEqual(account.changes.count, 3)
        store.refreshFavorites()
        await settle(store)
        XCTAssertEqual(store.settings.favoriteGameIds, ["debug-store-1", "debug-store-2", "debug-store-4"])
        XCTAssertEqual(account.changes.count, 3, "not again before the next catalog read")

        account.failure = AccountChangeRefused()
        store.debugReadFavoriteFlags(games)
        await settle(store)
        XCTAssertEqual(store.settings.favoriteGameIds, ["debug-store-4"])
        XCTAssertEqual(store.settings.favoritesAccount, "idp:account-test")
    }

    func testAnotherAccountNeverShowsOrUploadsTheseFavourites() async {
        let account = Account()
        let store = makeStore(account, pins: ["debug-store-1"], favoritesAccount: "")
        store.installDebugAccount(Self.session(user: "someone-else"), games: games)
        XCTAssertEqual(store.settings.favoriteGameIds, [])
        store.debugReadFavoriteFlags(games)
        store.refreshFavorites()
        await settle(store)
        XCTAssertTrue(account.changes.isEmpty)
        XCTAssertEqual(store.settings.favoritesAccount, "idp:someone-else")
    }

    func testFavouriteListRulesForWhatNVIDIALeavesOut() {
        var favorites = AccountFavorites()
        XCTAssertEqual(favorites.merged(["a"]), ["a"], "nothing is known yet")
        var flagged = games[0]
        flagged.favorited = true
        favorites.readList(["b"])
        XCTAssertEqual(favorites.merged(["a"]), ["a", "b"], "the list alone does not promise to be complete")
        favorites.readFlags([flagged])
        XCTAssertEqual(favorites.merged(["a"]), ["b", "debug-store-0"])
        favorites.readList(["b", "debug-store-0"])
        favorites.readList(["b"])
        XCTAssertEqual(favorites.merged([]), ["b"], "an old flag does not keep one removed elsewhere")
        favorites.confirm(.init(id: "debug-store-0", favorited: false))
        favorites.readFlags([flagged])
        XCTAssertEqual(favorites.merged([]), ["b"], "a catalog page from before a removal does not undo it")
    }

    func testOldSettingsNameGamesByTheirAccountID() throws {
        let old = Data(#"{"favoriteGameIds":["uuid-1:714010","uuid-1:default","added:STEAM:12","uuid-2:x"]}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        XCTAssertEqual(settings.favoriteGameIds, ["uuid-1", "added:STEAM:12", "uuid-2"])
        XCTAssertEqual(settings.favoritesAccount, "")
    }

    // MARK: Requests

    func testRequestsAndTheirConfirmation() throws {
        let add = AccountLibraryChange.addFavorite(appID: "app-1")
        XCTAssertEqual(add.requestBody["query"] as? String,
            "mutation AddFavoriteApp($appId: String!, $locale: String!) { addFavoriteApp(language: $locale, appId: $appId) { app { id } } }")
        XCTAssertEqual(add.requestBody["variables"] as? [String: String], ["appId": "app-1", "locale": "en_US"])
        let select = AccountLibraryChange.selectOwned(appID: "app-1", variantID: "42")
        XCTAssertEqual(select.requestBody["query"] as? String,
            "mutation SelectOwnedVariant($cmsId: String!, $locale: String!) { selectOwnedVariant(language: $locale, variantId: $cmsId) { app { id } } }")
        XCTAssertEqual(select.requestBody["variables"] as? [String: String], ["cmsId": "42", "locale": "en_US"])
        XCTAssertTrue(add.isConfirmed(by: ["data": ["addFavoriteApp": ["app": ["id": "app-1"]]]]))
        XCTAssertFalse(add.isConfirmed(by: ["data": ["addFavoriteApp": ["app": ["id": "app-2"]]]]))
        XCTAssertFalse(add.isConfirmed(by: ["errors": [[:]], "data": ["addFavoriteApp": ["app": ["id": "app-1"]]]]))

        func panel(_ name: String) -> [String: Any] {
            ["data": ["panels": [["name": name, "sections": [["items": [
                ["__typename": "GameItem", "app": ["id": "app-1"]], ["__typename": "FilterItem"]]]]]]]]
        }
        XCTAssertEqual(GFNAPIClient.favoriteIDs(in: panel("FAVORITES")), ["app-1"])
        XCTAssertNil(GFNAPIClient.favoriteIDs(in: panel("MAIN")))
        XCTAssertNil(GFNAPIClient.favoriteIDs(in: ["errors": [[:]]]), "a failure must not empty the list")
        XCTAssertEqual(GFNAPIClient.favoriteIDs(in: ["data": ["panels": [[String: Any]]()]]), [])
    }

    func testOnlyADefiniteRefusalCountsAsOne() {
        func errors(_ code: String?) -> [String: Any] {
            ["errors": [["message": "x", "extensions": code.map { ["code": $0] } ?? [:]] as [String: Any]]]
        }
        for code in [nil, "INTERNAL_SERVER_ERROR", "UNAUTHENTICATED"] {
            XCTAssertNotNil(AccountLibraryChange.passingFailure(in: errors(code)))
        }
        XCTAssertNil(AccountLibraryChange.passingFailure(in: errors("BAD_USER_INPUT")))
    }

    // MARK: Default store and library

    func testLaunchersChosenBeforeMoveOnlyWhenTheAccountAnswers() async {
        let account = Account()
        account.failure = URLError(.notConnectedToInternet)
        let store = makeStore(account)
        store.settings.defaultGameVariantIds = ["debug-store-0:714010": "STEAM-714010", "debug-store-1:1": "STEAM-714011"]
        store.moveDefaultLaunchersToAccount()
        await wait("first try") { !account.changes.isEmpty }
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(store.settings.defaultGameVariantIds["debug-store-0:714010"], "STEAM-714010", "kept offline")
        account.failure = nil
        store.moveDefaultLaunchersToAccount()
        await wait("moved") { store.settings.defaultGameVariantIds.isEmpty }
        XCTAssertEqual(store.defaultLaunchOption(for: games[0])?.storefront, "STEAM")
        XCTAssertNil(store.defaultLaunchOption(for: games[1]), "not owned there")
    }

    func testTheDefaultStoreIsTheAccountsAndGoesBackWhenItFails() async throws {
        let account = Account()
        var game = games[0]
        game = AccountLibraryChange.addOwned(appID: game.favoriteID, variantID: "814010").applied(to: game)
        let store = makeStore(account, games: [game])
        XCTAssertEqual(store.launchChoice(for: game), .chooseLauncher)
        let epic = try XCTUnwrap(game.launchOptions.last)
        store.setDefaultLauncher(epic, for: game)
        XCTAssertEqual(store.defaultLaunchOption(for: game)?.id, epic.id, "an open sheet's older copy sees it too")
        XCTAssertFalse(store.canSetDefaultLauncher(epic, for: game))
        await wait("select") { account.changes == [.selectOwned(appID: "debug-store-0", variantID: "814010")] }

        account.failure = URLError(.timedOut)
        store.setDefaultLauncher(game.launchOptions[0], for: game)
        XCTAssertEqual(store.defaultLaunchOption(for: game)?.storefront, "STEAM")
        await wait("undo") { store.accountChangeError != nil }
        XCTAssertEqual(store.defaultLaunchOption(for: game)?.id, epic.id)

        store.setDefaultLauncher(game.launchOptions[0], for: game)
        store.setDefaultLauncher(epic, for: game)
        store.setDefaultLauncher(game.launchOptions[0], for: game)
        await wait("all undone") { account.changes.count == 5 && store.defaultLaunchOption(for: game)?.id == epic.id }

        let unowned = games[1]
        XCTAssertFalse(store.canSetDefaultLauncher(unowned.launchOptions[0], for: unowned))
    }

    func testAnOwnedGameJoinsAndLeavesTheAccountLibrary() async throws {
        let account = Account()
        let store = makeStore(account, games: [games[0]])
        let game = games[1]
        let steam = game.launchOptions[0]
        try await store.addToLibrary(steam, of: game)
        XCTAssertEqual(account.changes, [.addOwned(appID: "debug-store-1", variantID: steam.appId)])
        XCTAssertEqual(store.libraryGames.map(\.favoriteID), ["debug-store-1", "debug-store-0"])
        XCTAssertTrue(store.canRemoveFromLibrary(steam, of: game))
        XCTAssertFalse(store.canRemoveFromLibrary(games[0].launchOptions[0], of: games[0]), "a store sync owns that one")

        try await store.removeFromLibrary(steam, of: game)
        XCTAssertEqual(store.libraryGames.map(\.favoriteID), ["debug-store-0"])

        account.failure = AccountChangeRefused()
        do {
            try await store.addToLibrary(steam, of: game)
            XCTFail("a refused game was added")
        } catch {
            XCTAssertEqual(store.libraryGames.map(\.favoriteID), ["debug-store-0"])
        }
    }
}
