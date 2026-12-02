import QtQuick
import OpenNOW

// Finding a game's community layouts on Steam, against the fixture network the smoke run gives
// SteamLayoutSearch and SteamLayouts. With `--route controllers` it runs in Settings > Controls:
// the key goes through the core, results are listed best first without repeats, Made for and
// words narrow them, one is imported, and a rejected key and an empty answer are told. With
// `--route stream` it runs on the stream's Controllers page, where an imported layout becomes the
// selected pad's layout for the game being streamed.
QtObject {
    id: fixture
    property int key: 0
    property int modifiers: 0
    property int step: 0
    property Item parent: null
    readonly property bool streamMode: argument("--route", "") === "stream"
    readonly property string sessionId: "steam-layout-search-fixture"
    property string importedId: ""

    readonly property var steamPad: ({instanceId: 15, slot: 1, name: "Steam Controller", family: "generic",
        powerState: "onBattery", batteryPercent: 64, charging: false,
        profileKey: "serial:28de:1205:searchfixture01", hasSerial: true,
        extraButtons: ["paddle1", "paddle2", "paddle3", "paddle4"], hasGyro: true, touchpads: 2, steamLayout: true})

    property QtObject client: QtObject {
        property string state: "ready"
        property string lastError: ""
        property var calls: []
        signal responseReceived(string requestId, var result)
        signal requestFailed(string requestId, string code, string message)
        signal eventReceived(string name, var payload)
        function markUiReady() {}
        function logShellDiagnostic(message) {}
        function request(method, params, timeout) {
            const id = "steam-search-fixture-" + (calls.length + 1)
            calls = calls.concat([{id: id, method: method, params: params}])
            return id
        }
        function cancel(id) { return true }
    }

    property QtObject input: QtObject {
        property var flightDevices: []
        property var supportedFlightDevices: []
        property bool forwardFlightControls: true
        property var basePads: []
        property var controllerProfiles: ({})
        property bool swapControllerAB: false
        property int leftStickDeadzone: 5
        property int rightStickDeadzone: 5
        property int vibrationIntensity: 100
        property var steamMenus: []
        property var steamInputTuning: ({})
        property string gameTitle: ""
        readonly property string gameLayoutKey: gameTitle.trim().toLowerCase()
        signal steamActionSetChanged(string title)
        signal streamShortcutRequested(string action)
        function tuned(pad) {
            const profile = controllerProfiles[pad.profileKey] || {}
            const games = profile.gameLayouts || {}
            const forGame = gameLayoutKey !== "" && typeof games[gameLayoutKey] === "string"
            const tunedPad = Object.assign({}, pad, {
                leftStickDeadzone: profile.leftStickDeadzone ?? leftStickDeadzone,
                rightStickDeadzone: profile.rightStickDeadzone ?? rightStickDeadzone,
                vibrationIntensity: profile.vibrationIntensity ?? vibrationIntensity,
                layout: forGame ? games[gameLayoutKey] : profile.layout || ""
            })
            if (forGame) tunedPad.gameLayout = games[gameLayoutKey]
            return tunedPad
        }
        readonly property var availableControllers: basePads.map(pad => tuned(pad))
        property int inputControllerId: 0
        readonly property var controllers: availableControllers
        readonly property int controllerCount: controllers.length
        property bool shellCaptureEnabled: true
        property bool inputSuspended: false
        property bool shellInputBlocked: false
        readonly property bool shellInputDraining: false
        property bool leftStickNavigationEnabled: true
        function stickSample(instanceId) { return ({}) }
        function testRumble(instanceId) { return true }
        signal controllerActivity()
        signal shellInputSkipRequested()
        signal controllerActivityDetailed(string device, string control, int value)
    }

    function check(ok, message) { if (!ok) throw new Error("Steam layout search: " + message) }
    function find(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (const child of item.children || []) {
            const result = find(child, name)
            if (result) return result
        }
        return null
    }
    function need(name) {
        const item = find(parent, name)
        check(item !== null, name + " exists")
        return item
    }
    function argument(name, fallback) {
        const args = Qt.application.arguments
        const index = args.indexOf(name)
        return index >= 0 && index + 1 < args.length ? args[index + 1] : fallback
    }
    function calls(method) { return client.calls.filter(call => call.method === method) }
    function lastCall(method) { const list = calls(method); return list[list.length - 1] }
    function search() { return need("steamLayoutSearch") }
    function field(name) { return find(search(), name) }
    function resultIds() { return SteamLayoutSearch.results.map(result => result.id) }
    function row(index) { return find(search(), "steamLayoutResult-" + index) }
    function setText(name, text) {
        const input = field(name)
        input.text = text
        input.editingFinished()
    }
    function startSearch() {
        const button = field("steamLayoutSearchButton")
        check(button.enabled, "Search can be pressed")
        button.clicked()
        check(SteamLayoutSearch.searching, "the search starts")
    }
    function profiles() { return ShellStore.settings.controllerProfiles || ({}) }
    function reveal(item, above) {
        let flick = item.parent
        while (flick && flick.contentY === undefined) flick = flick.parent
        if (!flick) return
        const position = item.mapToItem(flick.contentItem, 0, 0)
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, position.y - above))
    }

    function run(root) {
        parent = root
        const owner = ShellStore.settingsOwnerState
        ShellStore.settings = Object.assign({}, ShellStore.settings, {controllerProfiles: {}})
        owner.confirmedSettings = Object.assign({}, owner.settings)
        owner.coreClient = client
        owner.ready = true
        input.basePads = [steamPad]
        if (streamMode) {
            ShellStore.streamerStartRequestId = sessionId
            ShellStore.streamInputPauseRequestId = sessionId
            ShellStore.selectedGame = {title: "Acceptance Quest", imageUrl: ""}
            ShellStore.catalogGames = [{id: "acceptance", title: "Acceptance Quest", launchAppId: "1245620", variants: []}]
            ShellStore.activeSession = {sessionId: sessionId, appId: "1245620", phase: "ready", status: 2,
                streamProfile: {height: 1080, codec: "h264"}}
            ShellStore.streamer = {status: "streaming", sessionId: sessionId, fps: 60, bitrateMbps: 30,
                transport: "nvst", codec: "h264", mediaBackend: "videotoolbox"}
            ShellStore.streamState = "streaming"
            ShellStore.streamStartedAtMs = Date.now() - 60000
            AppController.showOverlay("desktop-stream-menu")
        }
        return true
    }

    readonly property var settingsSteps: [
        function() {
            const toggle = find(parent, "steamLayoutSearchToggle")
            if (!toggle) return false
            check(find(parent, "steamLayoutSearch") === null, "the search stays closed until asked for")
            check(calls("steam.webApiKey.get").length === 0, "the key is not read before the search opens")
            toggle.clicked()
            return true
        },
        function() {
            if (!find(parent, "steamLayoutSearch") || need("steamLayoutSearchDisclosure").revealProgress < 1) return false
            const load = lastCall("steam.webApiKey.get")
            check(load !== undefined, "opening the search reads the saved key from the core")
            client.responseReceived(load.id, {key: "", storage: "none"})
            check(field("steamWebApiKeyField").echoMode === TextInput.Password, "the key is hidden as it is typed")
            check(field("steamLayoutSearchGame").text === "", "without a stream the game is left empty")
            setText("steamLayoutSearchGame", "Acceptance Quest")
            check(!field("steamLayoutSearchButton").enabled, "there is no search without a key")
            check(calls("steam.webApiKey.set").length === 0, "nothing is saved before a key is typed")
            setText("steamWebApiKeyField", "  fixture-key ")
            const save = lastCall("steam.webApiKey.set")
            check(save && save.params.key === "fixture-key", "the typed key is saved through the core, trimmed")
            client.responseReceived(save.id, {storage: "secure-store"})
            check(ShellStore.steamWebApiKey === "fixture-key" && ShellStore.steamWebApiKeyStorage === "secure-store",
                "the shell holds the saved key")
            check(JSON.stringify(ShellStore.settings).indexOf("fixture-key") < 0, "the key is not a setting")
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(SteamLayoutSearch.failure === "", "the search worked")
            check(JSON.stringify(resultIds()) === JSON.stringify(["3100000001", "3100000002", "3100000003", "3100000004"]),
                "layouts filed under the name come first, then each matching game's, once each: " + JSON.stringify(resultIds()))
            check(row(0).title === "Shortcut Layout" && row(3).title === "Deck Layout", "each result is listed")
            check(row(1).description === "Steam Controller · 1200 users · touch menu, keyboard",
                "a result names its controller, users and features: " + row(1).description)
            check(row(3).description === "Steam Deck · 5 users · radial menu", "Steam Deck layouts are named")
            check(find(row(2), "steamLayoutResultNative").visible && !find(row(1), "steamLayoutResultNative").visible,
                "only layouts built on the game's own actions are flagged")
            check(find(row(1), "steamLayoutResultSummary").visible && !find(row(2), "steamLayoutResultSummary").visible,
                "the author's summary is shown when there is one")
            check(!find(row(1), "steamLayoutResultImported").visible, "nothing is imported yet")
            check(!need("steamLayoutSearchEmpty").visible, "results are not an empty answer")
            need("steamLayoutMadeFor-controller_neptune").clicked()
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(JSON.stringify(resultIds()) === JSON.stringify(["3100000003", "3100000004"]),
                "Made for narrows the results: " + JSON.stringify(resultIds()))
            field("steamLayoutSearchWords").text = "deck"
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(JSON.stringify(resultIds()) === JSON.stringify(["3100000004"]), "words narrow the results")
            field("steamLayoutSearchWords").text = ""
            need("steamLayoutMadeFor-").clicked()
            setText("steamWebApiKeyField", "rejected")
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(SteamLayoutSearch.failure === "key-rejected" && search().message === "Steam did not accept that Web API key.",
                "a rejected key is told: " + search().message)
            check(SteamLayoutSearch.results.length === 0 && !need("steamLayoutSearchEmpty").visible,
                "a failure is not an empty answer")
            // The core is asked once at a time; the newer key follows the answer.
            setText("steamWebApiKeyField", "fixture-key")
            const pending = calls("steam.webApiKey.set")
            check(pending[pending.length - 1].params.key === "rejected", "the second save waits for the first")
            client.responseReceived(pending[pending.length - 1].id, {storage: "secure-store"})
            const follow = lastCall("steam.webApiKey.set")
            check(follow.params.key === "fixture-key", "the last key typed is the one saved")
            client.responseReceived(follow.id, {storage: "memory"})
            check(search().children.some(child => child.description !== undefined
                && child.description.indexOf("kept only until OpenNOW closes") >= 0), "a key held in memory is told")
            setText("steamLayoutSearchGame", "Nothing Here")
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(SteamLayoutSearch.failure === "" && need("steamLayoutSearchEmpty").visible, "an empty answer is told")
            // Closing and opening the search again starts it afresh.
            need("steamLayoutSearchToggle").clicked()
            return true
        },
        function() {
            if (find(parent, "steamLayoutSearch")) return false
            need("steamLayoutSearchToggle").clicked()
            return true
        },
        function() {
            if (!find(parent, "steamLayoutSearch") || need("steamLayoutSearchDisclosure").revealProgress < 1) return false
            check(!SteamLayoutSearch.searched && !need("steamLayoutSearchEmpty").visible,
                "a reopened search does not repeat the earlier empty answer")
            check(field("steamWebApiKeyField").text === "fixture-key", "the saved key is kept")
            setText("steamLayoutSearchGame", "Acceptance Quest")
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(resultIds().length === 4, "the game's layouts are back")
            const button = find(row(1), "steamLayoutResultImport")
            check(button.text === "Import" && button.enabled, "a result can be imported")
            button.clicked()
            check(SteamLayouts.importing && button.text === "Importing…" && !find(row(0), "steamLayoutResultImport").enabled,
                "one import at a time")
            return true
        },
        function() {
            if (SteamLayouts.importing) return false
            const entry = SteamLayouts.layouts.find(layout => layout.workshopId === "3100000002")
            check(entry !== undefined && entry.title === "Healer Layout", "the layout is in the library")
            check(search().message === "Imported Healer Layout.", "the import is told: " + search().message)
            check(find(row(1), "steamLayoutResultImported").visible && find(row(1), "steamLayoutResultImport").text === "Import again",
                "the result shows it is imported")
            check(!find(row(0), "steamLayoutResultImported").visible, "other results are not")
            // Importing it again replaces the copy.
            find(row(1), "steamLayoutResultImport").clicked()
            return true
        },
        function() {
            if (SteamLayouts.importing) return false
            check(SteamLayouts.layouts.filter(layout => layout.workshopId === "3100000002").length === 1,
                "importing again keeps one copy")
            // Clearing the key removes the saved one.
            setText("steamWebApiKeyField", "")
            const clear = lastCall("steam.webApiKey.set")
            check(clear.params.key === "" && !field("steamLayoutSearchButton").enabled, "an empty key is removed and blocks searches")
            client.responseReceived(clear.id, {storage: "none"})
            // The state for the screenshot: the results with one imported and one flagged.
            setText("steamWebApiKeyField", "fixture-key")
            client.responseReceived(lastCall("steam.webApiKey.set").id, {storage: "secure-store"})
            reveal(field("steamLayoutSearchButton"), 150)
            return true
        }
    ]

    readonly property var streamSteps: [
        function() {
            const drawer = find(parent, "streamControllersRow")
            if (!drawer) return false
            drawer.clicked()
            const page = need("streamControllersPage")
            page.selectedInstanceId = steamPad.instanceId
            // An earlier search, as one made in Settings or for another game would leave behind.
            SteamLayoutSearch.search("Acceptance Quest", "deck", "", "fixture-key")
            check(SteamLayoutSearch.searching, "the earlier search starts")
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(resultIds().length === 1 && SteamLayoutSearch.searched, "the earlier search found a layout")
            const button = need("controllerFindLayouts")
            check(input.gameTitle === "Acceptance Quest", "the streamed game's title reaches the input owner")
            check(button.visible && button.text === "Find layouts for Acceptance Quest", "the pad offers to find layouts for the game")
            check(!need("controllerLayout").visible, "no layouts are imported yet")
            button.clicked()
            return true
        },
        function() {
            if (!find(parent, "steamLayoutSearch") || need("controllerLayoutSearchDisclosure").revealProgress < 1) return false
            check(field("steamLayoutSearchGame").text === "Acceptance Quest", "the game is filled in")
            check(SteamLayoutSearch.results.length === 0 && !SteamLayoutSearch.searched && row(0) === null
                && !need("steamLayoutSearchEmpty").visible, "the search opens empty, without the earlier answer")
            const load = lastCall("steam.webApiKey.get")
            check(load !== undefined, "the saved key is read")
            client.responseReceived(load.id, {key: "fixture-key", storage: "secure-store"})
            check(field("steamWebApiKeyField").text === "fixture-key", "the saved key fills the field")
            const page = need("streamControllersPage")
            check(page.focusItems.indexOf(field("steamLayoutSearchButton")) >= 0
                && page.focusItems.indexOf(need("controllerFindLayouts")) >= 0, "the search can be reached without a mouse")
            startSearch()
            return true
        },
        function() {
            if (SteamLayoutSearch.searching) return false
            check(resultIds().length === 4, "the game's layouts are listed")
            find(row(0), "steamLayoutResultImport").clicked()
            return true
        },
        function() {
            if (SteamLayouts.importing) return false
            const entry = SteamLayouts.layouts.find(layout => layout.workshopId === "3100000001")
            check(entry !== undefined, "the layout is imported")
            importedId = entry.id
            const profile = profiles()[steamPad.profileKey]
            check(profile && profile.gameLayouts && profile.gameLayouts["acceptance quest"] === importedId,
                "the layout is used on this pad for the game being streamed")
            check(profile.layout === undefined, "the pad's layout for other games is left alone")
            check(search().message === "Imported Shortcut Layout. It is now the layout in use.", "the import is told: " + search().message)
            check(need("controllerGameLayout").visible && need("controllerGameLayout").value === importedId,
                "For Acceptance Quest shows the new layout")
            check(need("controllerLayoutNotice").visible && need("controllerLayoutNotice").title === "Shortcut Layout",
                "the pad now runs it")
            reveal(need("controllerLayout"), 8)
            return true
        }
    ]
    readonly property var steps: streamMode ? streamSteps : settingsSteps

    function advance() {
        if (step >= steps.length) return 1
        const result = steps[step]()
        if (result !== false) step += 1
        return step >= steps.length ? 1 : 0
    }
}
