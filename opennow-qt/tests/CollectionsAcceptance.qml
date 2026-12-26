import QtQuick
import OpenNOW

QtObject {
    id: test
    property Component homeScreen: Component { DesktopHomeScreen {} }
    property Component consoleLibrary: Component { LibraryScreen {} }
    property Component consoleStore: Component { StoreScreen {} }
    property QtObject client: QtObject {
        property string state: "ready"
        property string lastError: ""
        property int sequence: 0
        property var requests: []
        signal responseReceived(string requestId, var result)
        signal requestFailed(string requestId, string code, string message)
        signal eventReceived(string name, var payload)
        function markUiReady() {}
        function logShellDiagnostic(message) {}
        function request(method, params, timeout) {
            const id = "collections-test-" + (++sequence)
            requests.push({id: id, method: method, params: params})
            return id
        }
        function cancel(id) { requestFailed(id, "cancelled", "Cancelled"); return true }
    }

    function check(condition, message) {
        if (!condition)
            throw new Error("Collections acceptance: " + message)
    }

    function find(item, name) {
        if (item.objectName === name)
            return item
        const children = item.children || []
        for (let i = 0; i < children.length; ++i) {
            const found = find(children[i], name)
            if (found)
                return found
        }
        return null
    }

    function game(index) {
        return {id: "row-" + index, uuid: "row-" + index, title: "Row " + String(index).padStart(3, "0"),
            availableStores: ["Steam", "Epic"], genres: ["ACTION"], playabilityState: "PLAYABLE",
            isInLibrary: true, selectedVariantIndex: 0, lastPlayed: null, imageUrl: "qrc:/qt/qml/OpenNOW/res/brand/desktop-renew.jpg",
            variants: [{id: String(index + 100), store: "Steam", libraryStatus: "MANUAL", gfnStatus: "AVAILABLE", playStatus: "PLAYABLE"},
                {id: String(index + 500), store: "Epic", libraryStatus: "NOT_OWNED"}]}
    }

    function tiles(grid) {
        grid.forceLayout()
        const found = []
        for (let index = 0; index < grid.count; ++index) {
            const tile = grid.itemAtIndex(index)
            if (tile) found.push(tile)
        }
        return found
    }

    // Rows look their game up by index, so every visible row must show the game now at that index.
    function checkTiles(grid, games, message) {
        const shown = tiles(grid)
        check(grid.count === games.length && (games.length === 0 || shown.length > 0), message + ": wrong row count")
        for (const tile of shown)
            check(tile.game === games[tile.index], message + ": row " + tile.index + " shows the wrong game")
        return shown
    }

    function verifyDesktopLibraryUpdates(screen) {
        const grid = find(screen, "desktopLibraryGrid")
        check(grid !== null, "library grid is missing")
        ShellStore.catalogGames = Array.from({length: 200}, (unused, index) => game(index))
        checkTiles(grid, screen.games, "first library")

        grid.contentY = 600
        const scrolled = checkTiles(grid, screen.games, "scrolled library")
        const list = screen.games
        const counts = screen.filterCounts
        ShellStore.applySetting("windowWidth", 1234)
        ShellStore.settings = Object.assign({}, ShellStore.settings)
        check(screen.games === list && screen.filterCounts === counts, "an unrelated setting recalculated the library")
        // The core reports each saved setting back as an equal copy.
        ShellStore.applySetting("hiddenGameIds", [])
        ShellStore.applySetting("gameCollections", JSON.parse(JSON.stringify(ShellStore.gameCollections)))
        check(screen.games === list && screen.filterCounts === counts, "an unchanged list recalculated the library")
        ShellStore.applySetting("favoriteGameIds", ["row-20"])
        check(screen.games === list && ShellStore.isFavorite(list[20]) && !ShellStore.isFavorite(list[21]),
            "a Home pin was lost or recalculated the library")
        check(grid.contentY === 600 && tiles(grid)[0] === scrolled[0], "a settings change moved or rebuilt the library")

        // Same number of games, different contents.
        const row = scrolled[0].index
        const changed = Object.assign(game(row), {title: "Renamed", lastPlayed: "2026-12-01T00:00:00Z", isInLibrary: false,
            imageUrl: "qrc:/qt/qml/OpenNOW/res/icons/store-steam.svg", availableStores: ["Epic"], variants: [{id: "900", store: "Epic", libraryStatus: "NOT_OWNED"}]})
        ShellStore.catalogGames = ShellStore.catalogGames.map((entry, index) => index === row ? changed : entry)
        checkTiles(grid, screen.games, "refreshed library")
        const tile = grid.itemAtIndex(row)
        const labels = find(tile, "desktopGameLabels")
        check(tile.game.title === "Renamed" && grid.contentY === 600, "a changed game was not shown in place")
        check(labels.launchers.length === 1 && !labels.launchers[0].owned, "ownership did not update in place")
        const art = tile.contentItem.children[0]
        check(art.artwork === "qrc:/qt/qml/OpenNOW/res/icons/store-steam.svg" && art.fallbackTitle === "Renamed", "artwork or title did not update in place")
        check(screen.filterCounts.steam === 199 && screen.filterCounts.epic === 200 && screen.filterCounts.ready === 199,
            "filter counts ignored a changed game")

        ShellStore.toggleHidden(screen.games[0])
        check(screen.games.length === 199 && screen.games[0].id === "row-1" && screen.filterCounts.hidden === 1
            && screen.filterCounts.all === 199, "a hidden game stayed in the library")
        checkTiles(grid, screen.games, "hidden game")
        ShellStore.toggleHidden(ShellStore.catalogGames[0])
        check(screen.games.length === 200 && screen.filterCounts.hidden === 0, "a restored game stayed hidden")
        checkTiles(grid, screen.games, "restored game")

        grid.contentY = 600
        screen.activeFilter = "epic"
        check(screen.games.length === 200 && grid.contentY === 0, "a filter kept the previous scroll position")
        screen.activeFilter = "steam"
        checkTiles(grid, screen.games, "store filter")
        screen.activeFilter = "all"
        screen.searchQuery = "Row 01"
        checkTiles(grid, screen.games, "search")
        check(screen.games.length === 10, "search returned the wrong games")
        grid.currentIndex = 9
        screen.searchQuery = "Row 019"
        checkTiles(grid, screen.games, "narrower search")
        check(grid.currentIndex === 0, "the current row is outside the narrower list")
        screen.searchQuery = "no such game"
        checkTiles(grid, screen.games, "empty search")
        screen.searchQuery = ""

        screen.contextGame = screen.games[5]
        ShellStore.catalogGames = ShellStore.catalogGames.slice(0, 3)
        checkTiles(grid, screen.games, "removed games")
        check(screen.contextGame.id === "row-5", "a library update changed the game behind an open menu")
        screen.closeContext()

        const label = screen.filters[1].label
        ShellStore.applySetting("appLanguage", "es")
        check(screen.filters[1].label !== label, "filter labels ignored the language")
        ShellStore.applySetting("appLanguage", "system")
        check(screen.filters[1].label === label, "filter labels kept the old language")
        ShellStore.applySetting("favoriteGameIds", [])
    }

    function verifyDesktopHomeUpdates(host) {
        ShellStore.catalogGames = Array.from({length: 40}, (unused, index) => game(index))
        const home = homeScreen.createObject(host, {active: false})
        const list = home.games
        ShellStore.applySetting("windowWidth", 1235)
        check(home.games === list, "an unrelated setting recalculated Home")
        ShellStore.applySetting("favoriteGameIds", ["row-7"])
        check(home.games === list && home.favoriteGames.length === 1 && home.favoriteGames[0].id === "row-7"
            && !home.libraryGames.some(entry => entry.id === "row-7"), "a pinned game did not reach Home")
        ShellStore.applySetting("favoriteGameIds", [])
        check(home.favoriteGames.length === 0, "an unpinned game stayed on Home")
        ShellStore.applySetting("hiddenGameIds", ["row-0"])
        check(home.games.length === 39 && home.libraryGames[0].id === "row-1", "a hidden game stayed on Home")
        ShellStore.applySetting("hiddenGameIds", [])
        ShellStore.catalogGames = ShellStore.catalogGames.map((entry, index) => index === 9
            ? Object.assign({}, entry, {lastPlayed: "2026-12-02T00:00:00Z"}) : entry)
        check(home.jumpGames.length === 1 && home.jumpGames[0].id === "row-9", "a played game did not reach Jump back in")
        home.destroy()
    }

    function verifyConsoleUpdates(host) {
        ShellStore.catalogGames = Array.from({length: 60}, (unused, index) => game(index))
        const library = consoleLibrary.createObject(host, {width: 1920, height: 1080, visible: false})
        const grid = find(library, "consoleLibraryGrid").children[0]
        checkTiles(grid, library.games, "console library")
        const tile = grid.itemAtIndex(0)
        library.sortIndex = 4
        ShellStore.applySetting("favoriteGameIds", ["row-30"])
        checkTiles(grid, library.games, "console pins first")
        check(library.games[0].id === "row-30" && grid.itemAtIndex(0) === tile && tile.children[0].pinned
            && !grid.itemAtIndex(1).children[0].pinned, "a console pin did not update the grid")
        ShellStore.applySetting("favoriteGameIds", [])
        check(library.games[0].id === "row-0" && !tile.children[0].pinned, "a console pin was not removed")
        // Scrolled with the wheel, so the first game is still the selected one.
        grid.contentY = 600
        library.applyFilter(0, 1)
        check(library.games.length === 60 && grid.currentIndex === 0 && grid.contentY === 0,
            "a console sort kept the previous scroll position")
        grid.contentY = 600
        library.resetFilters()
        check(grid.currentIndex === 0 && grid.contentY === 0, "resetting console filters kept the previous scroll position")
        grid.currentIndex = 12
        library.searchQuery = "Row 01"
        checkTiles(grid, library.games, "console search")
        check(library.games.length === 10 && library.selectedGame === library.games[grid.currentIndex],
            "console search lost the selected game")
        library.searchQuery = "Row 02"
        checkTiles(grid, library.games, "console search of equal length")
        check(grid.itemAtIndex(0).children[0].title === "Row 020" && library.selectedGame.id === "row-20",
            "an equally long search kept old games")
        library.searchQuery = "no such game"
        checkTiles(grid, library.games, "empty console search")
        check(library.selectedGame === null, "an empty search kept a selection")
        library.destroy()

        const storeGames = ShellStore.storeGames
        const store = consoleStore.createObject(host, {width: 1920, height: 1080, visible: false})
        const storeGrid = find(store, "consoleStoreGrid")
        ShellStore.storeGames = ShellStore.catalogGames.slice(0, 40)
        checkTiles(storeGrid, store.games, "console store")
        ShellStore.storeGames = ShellStore.catalogGames.slice(10, 50)
        checkTiles(storeGrid, store.games, "replaced console store")
        check(storeGrid.itemAtIndex(0).children[0].title === "Row 010", "the store kept an old title")
        ShellStore.storeGames = ShellStore.catalogGames.slice(0, 2)
        checkTiles(storeGrid, store.games, "shorter console store")
        store.destroy()
        ShellStore.storeGames = storeGames
    }

    function complete() {
        const request = client.requests[client.requests.length - 1]
        check(request.method === "settings.set" && request.params.key === "gameCollections", "wrong persistence boundary")
        client.responseReceived(request.id, {key: "gameCollections", value: request.params.value})
        client.eventReceived("settings.changed", {key: "gameCollections", value: request.params.value})
        check(!ShellStore.collectionsBusy, "save did not finish")
    }

    function run(item) {
        const screen = find(item, "desktopLibraryScreen")
        check(screen !== null, "library screen not rendered")
        const originalGames = ShellStore.catalogGames.slice()
        ShellStore.settings = {gameCollections: [], hiddenGameIds: [], favoriteGameIds: [], desktopRailCollapsed: false,
            appTheme: ShellStore.settings.appTheme || "dark"}
        ShellStore.catalogGames = [
            {uuid: "game-a", id: "variant-a", title: "First game", availableStores: ["Steam"]},
            {id: "game-b", title: "Second game", availableStores: ["Epic"]},
            {launchAppId: "game-c", title: "Third game", availableStores: ["Steam"]}
        ]
        const retainedFilter = find(screen, "libraryFilter-all")
        check(retainedFilter !== null, "library filter was not created")
        check(ShellStore.gameCollections.length === 0 && screen.games.length === 3, "default collections must be empty")
        check(!ShellStore.createCollection("  ", null) && ShellStore.collectionError !== "", "blank name accepted")
        check(!ShellStore.createCollection("x".repeat(81), null), "long name accepted")
        check(ShellStore.createCollection("  Weekend games  ", null), "create rejected")
        check(ShellStore.collectionsBusy && ShellStore.gameCollections.length === 0, "unconfirmed write appeared saved")
        const before = client.requests.length
        check(!ShellStore.createCollection("Concurrent", null) && client.requests.length === before, "concurrent full-list write dispatched")
        complete()
        const first = ShellStore.gameCollections[0].id
        check(ShellStore.gameCollections[0].name === "Weekend games", "name not trimmed")
        check(!ShellStore.createCollection("WEEKEND GAMES", null), "duplicate name accepted")
        ShellStore.activeCollectionId = first
        check(screen.games.length === 0, "empty folder leaked catalog games")
        check(ShellStore.toggleCollectionGame(first, ShellStore.catalogGames[0]), "add rejected")
        complete()
        check(screen.games.length === 1 && screen.games[0].uuid === "game-a", "membership did not reactively filter")
        check(ShellStore.isInCollection({uuid: "game-a", id: "other-variant"}, first), "membership did not use canonical identity")
        check(ShellStore.createCollection("With friends", ShellStore.catalogGames[0]), "create with game rejected")
        complete()
        const second = ShellStore.gameCollections[1].id
        check(ShellStore.isInCollection(ShellStore.catalogGames[0], first)
            && ShellStore.isInCollection(ShellStore.catalogGames[0], second), "multiple membership lost")
        check(ShellStore.renameCollection(first, "Slow Sundays"), "rename rejected")
        complete()
        check(screen.collection.name === "Slow Sundays" && screen.games.length === 1, "rename lost identity or games")
        check(ShellStore.toggleCollectionGame(first, ShellStore.catalogGames[0]), "remove rejected")
        complete()
        check(screen.games.length === 0 && ShellStore.isInCollection(ShellStore.catalogGames[0], second), "remove affected another collection")
        check(ShellStore.toggleCollectionGame(first, ShellStore.catalogGames[1]), "second game rejected")
        complete()
        screen.searchQuery = "First"
        check(screen.games.length === 0, "search ignored collection")
        screen.searchQuery = ""
        screen.activeFilter = "steam"
        check(screen.games.length === 0, "store filter ignored collection")
        screen.activeFilter = "all"
        ShellStore.applySetting("hiddenGameIds", ["game-b"])
        check(screen.games.length === 0, "hidden game leaked into collection")
        check(find(screen, "libraryFilter-all") === retainedFilter,
            "updating library counts destroyed an existing filter control")
        screen.activeFilter = "hidden"
        check(screen.games.length === 1, "hidden collection member cannot be recovered")
        ShellStore.applySetting("hiddenGameIds", [])
        screen.activeFilter = "all"
        const persisted = JSON.stringify(ShellStore.gameCollections)
        check(ShellStore.renameCollection(first, "Failed rename"), "failure setup rejected")
        client.requestFailed(client.requests[client.requests.length - 1].id, "io_error", "Disk full")
        check(!ShellStore.collectionsBusy && ShellStore.collectionError === "Disk full"
            && JSON.stringify(ShellStore.gameCollections) === persisted, "failed write lost saved state")
        check(ShellStore.renameCollection(first, "Disconnected"), "disconnect setup rejected")
        client.state = "failed"
        check(!ShellStore.collectionsBusy && ShellStore.collectionError !== "", "disconnect stranded save")
        client.state = "ready"
        check(JSON.stringify(ShellStore.gameCollections) === persisted, "disconnect replaced committed data")
        check(ShellStore.deleteCollection(first), "delete rejected")
        complete()
        check(ShellStore.activeCollectionId === "" && screen.games.length === 3, "delete did not restore all games")
        check(ShellStore.gameCollections.length === 1 && ShellStore.catalogGames.length === 3, "delete removed games")

        screen.editCollection("create", ShellStore.catalogGames[2])
        const field = find(item, "collectionNameField")
        const confirm = find(item, "collectionConfirmButton")
        check(field && confirm, "collection editor not rendered")
        const dialogBackground = find(item, "collectionDialogBackground")
        check(dialogBackground && dialogBackground.color === DesktopTokens.shell
            && field.background.color === DesktopTokens.raised, "collection editor does not follow the active theme")
        field.text = "Controller nights"
        check(confirm.enabled, "valid collection cannot be submitted")
        confirm.clicked()
        complete()
        check(screen.collection.name === "Controller nights" && screen.games.length === 1, "dialog failed to create, add and open collection")

        ShellStore.activeCollectionId = ""
        verifyDesktopLibraryUpdates(screen)
        verifyDesktopHomeUpdates(item)
        verifyConsoleUpdates(item)

        ShellStore.catalogGames = originalGames
        ShellStore.applySetting("gameCollections", [
            {id: second, name: "With friends", gameIds: originalGames.slice(0, 5).map(game => ShellStore.gameIdentity(game))},
            {id: "weekend", name: "Weekend games", gameIds: originalGames.slice(0, 3).map(game => ShellStore.gameIdentity(game))}
        ])
        ShellStore.activeCollectionId = second
        ShellStore.collectionError = ""
        return true
    }
}
