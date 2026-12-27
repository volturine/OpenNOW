import QtQuick

QtObject {
    property var settings: ({appTheme: "dark", favoriteGameIds: [], resolution: "1920x1080", fps: 60})
    property string previewThemePack: ""
    property bool ready: true
    property bool signedIn: true
    property var authSession: ({user: {displayName: "Controller test"}})
    property var activeSession: null
    property var regions: []
    property var regionPingResults: ({})
    property var catalogGames: [{id: "fixture-game", launchAppId: "12345", title: "Controller test game",
        availableStores: ["Steam"], variants: [{store: "Steam", inLibrary: true}]}]
    property var selectedGame: catalogGames[0]
    property bool catalogLoading: false
    property string catalogError: ""
    property string catalogSource: "account-library"
    property int catalogTotalCount: 1
    property int launchCount: 0
    property int detailsCount: 0
    property var selectedLaunchDecision: ({status:"ready",message:""})
    property bool cloudMutationBusy: false
    property string cloudMutationState: "idle"
    property string cloudMutationMessage: ""
    property var ownershipConfirmation: null
    readonly property var favoriteGameIds: settings.favoriteGameIds
    readonly property var favoriteGames: favoriteGameIds.map(id => catalogGames.find(game => game.id === id)).filter(Boolean)
    property string favoritesError: ""
    property var focusIndexes: ({})
    property var storeGames: []
    property string storeState: "ready"
    property string storeError: ""
    property string storeWarning: ""
    property int storeTotalCount: 0
    property bool storeLoading: false
    property bool storeHasMore: false
    signal storeSessionReset()
    function selectedGameActionLabel() { return "Play" }
    function activateSelectedGame() { launchSelectedGame() }
    function requestOwnershipConfirmation(action) {}
    function confirmOwnership() {}
    function selectPreferredVariant() {}
    function refreshSelectedMetadata() {}
    function refreshFavorites() {}

    function focusIndex(route) { return focusIndexes[route] || 0 }
    function rememberFocus(route, index) { focusIndexes = Object.assign({}, focusIndexes, {[route]: index}) }
    function ensureStore() {}
    function requestStorePage() {}
    function retryStore() {}
    function readinessNotice() { return "" }
    function artworkUrl(source) { return source }
    function retainArtwork(source) {}
    function releaseArtwork(source) {}
    function requestArtwork(source) {}
    function selectedLaunchAppId() { return selectedGame.launchAppId }
    function selectGameVariant(index) { selectedGame = Object.assign({}, selectedGame, {selectedVariantIndex: index}) }
    function isFavorite(game) { return game && settings.favoriteGameIds.indexOf(game.id) >= 0 }
    function toggleFavorite(game) {
        const ids = settings.favoriteGameIds.slice()
        const index = ids.indexOf(game.id)
        if (index >= 0) ids.splice(index, 1)
        else ids.push(game.id)
        settings = Object.assign({}, settings, {favoriteGameIds: ids})
    }
    function gameIdentity(game) { return game ? String(game.id || "") : "" }
    function homeTileSize(game) { return (settings.homeTileSizes || {})[gameIdentity(game)] === "wide" ? "wide" : "square" }
    function setHomeTileSize(game, size) {
        const sizes = Object.assign({}, settings.homeTileSizes || {})
        sizes[gameIdentity(game)] = size === "wide" ? "wide" : "square"
        settings = Object.assign({}, settings, {homeTileSizes: sizes})
    }
    function setHomeOrder(ids) { settings = Object.assign({}, settings, {favoriteGameIds: ids}) }
    function openGame(game) { selectedGame = game; detailsCount++ }
    function launchSelectedGame() { launchCount++ }
}
