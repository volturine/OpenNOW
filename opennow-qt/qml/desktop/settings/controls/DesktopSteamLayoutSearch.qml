import QtQuick
import QtQuick.Controls
import OpenNOW

// Searches Steam for community layouts for a game and imports the one the player picks. The
// Steam Web API key that searches need is kept by the core; SteamLayoutSearch asks Steam and
// SteamLayouts imports.
Column {
    id: root
    objectName: "steamLayoutSearch"
    // The game the search starts with, such as the one being streamed.
    property string initialGame: ""
    // Narrow hosts such as the stream menu stack every row.
    property bool compact: false
    // A host that puts an imported layout to use says so in the message.
    property bool assignsImports: false
    // Called with each layout's library ID once it has been imported from a result.
    signal imported(string layoutId)

    property string controllerType: ""
    property string importingId: ""
    property string message: ""
    readonly property string key: keyField.text.trim()
    readonly property string game: gameField.text.trim()
    readonly property bool canSearch: !SteamLayoutSearch.searching && key !== "" && game !== ""
    readonly property var madeFor: [
        {value: "", label: qsTr("Any"), width: 56},
        {value: "controller_triton", label: qsTr("Steam Controller"), width: 124},
        {value: "controller_neptune", label: qsTr("Steam Deck"), width: 92}
    ]
    // What can take focus from the keyboard or a controller, in order.
    readonly property var controls: [keyField, keyLink, gameField, wordsField, madeForChoice, searchButton]
        .concat(results.count >= 0 ? resultButtons() : [])

    function resultButtons() {
        const buttons = []
        for (let index = 0; index < results.count; ++index) {
            const row = results.itemAt(index)
            if (row) buttons.push(row.importButton)
        }
        return buttons
    }

    // Names written by a layout's author are shown as written, never as rich text.
    function plain(text) {
        return String(text || "").replace(/</g, "<​").replace(/&/g, "&​")
    }
    function controllerName(type) {
        switch (type) {
        case "controller_triton": return qsTr("Steam Controller")
        case "controller_neptune": return qsTr("Steam Deck")
        case "controller_steamcontroller_gordon": return qsTr("Steam Controller (2015)")
        case "controller_ps5": case "controller_ps5_edge": return "DualSense"
        case "controller_ps4": return "DualShock 4"
        case "controller_xboxone": case "controller_xbox360": case "controller_xboxelite": return "Xbox"
        case "controller_switch_pro": case "controller_switch2_pro": return "Switch Pro"
        case "": return qsTr("Any controller")
        default: return String(type).replace("controller_", "")
        }
    }
    function details(result) {
        const parts = [controllerName(String(result.controllerType || ""))]
        if (Number(result.subscriptions) > 0) parts.push(qsTr("%1 users").arg(Number(result.subscriptions)))
        if (result.features && result.features.length > 0) parts.push(result.features.join(", "))
        return parts.join(" · ")
    }
    function inLibrary(id) {
        return SteamLayouts.layouts.some(layout => String(layout.workshopId) === String(id))
    }
    function failureMessage() {
        switch (SteamLayoutSearch.failure) {
        case "key-rejected": return qsTr("Steam did not accept that Web API key.")
        case "network": return qsTr("Steam could not be reached: %1").arg(SteamLayoutSearch.failureDetail)
        default: return ""
        }
    }

    function search() {
        if (!canSearch) return
        ShellStore.setSteamWebApiKey(key)
        message = ""
        SteamLayoutSearch.search(game, wordsField.text, controllerType, key)
    }
    function importResult(result) {
        if (importingId !== "" || SteamLayouts.importing) return
        importingId = String(result.id)
        message = ""
        SteamLayouts.importFromSteam(importingId)
        // A reference that is not an ID fails at once, without a download.
        if (!SteamLayouts.importing) settleImport()
    }
    function settleImport() {
        if (importingId === "") return
        importingId = ""
        message = SteamLayouts.message
    }

    Component.onCompleted: {
        // The search is shared by every host: each opening starts empty, as on iOS, so layouts
        // found for another game are never offered to this one.
        SteamLayoutSearch.clear()
        ShellStore.loadSteamWebApiKey()
        keyField.text = ShellStore.steamWebApiKey
        gameField.text = initialGame
    }
    onInitialGameChanged: if (!gameField.activeFocus) gameField.text = initialGame
    Connections {
        target: ShellStore
        // The saved key arrives after the field is shown; one being typed is left alone.
        function onSteamWebApiKeyChanged() {
            if (!keyField.activeFocus) keyField.text = ShellStore.steamWebApiKey
        }
    }
    Connections {
        target: SteamLayoutSearch
        function onSearchingChanged() {
            if (!SteamLayoutSearch.searching) root.message = root.failureMessage()
        }
    }
    Connections {
        target: SteamLayouts
        function onLayoutImported(id) {
            if (root.importingId === "") return
            const entry = SteamLayouts.layouts.find(layout => layout.id === id)
            if (!entry || String(entry.workshopId) !== root.importingId) return
            root.importingId = ""
            root.message = root.assignsImports
                ? qsTr("Imported %1. It is now the layout in use.").arg(root.plain(entry.title))
                : qsTr("Imported %1.").arg(root.plain(entry.title))
            root.imported(id)
        }
        // The import has ended without a layout when nothing claimed it by then.
        function onImportingChanged() {
            if (!SteamLayouts.importing) Qt.callLater(root.settleImport)
        }
    }

    DesktopSettingsRow {
        width: parent.width; paperStyle: !root.compact; glyph: root.compact ? "" : "lock"
        title: qsTr("Steam Web API key")
        description: qsTr("Steam only answers searches that carry a Web API key. Any Steam account can create one: sign in, enter any domain name such as localhost, and copy the key here. It is kept in this computer's credential store and sent only to Steam. Importing by link or ID does not need it.")
            + (ShellStore.steamWebApiKeyStorage === "memory"
               ? "\n" + qsTr("The credential store is unavailable, so the key is kept only until OpenNOW closes.") : "")
            + (ShellStore.steamWebApiKeyMessage !== "" ? "\n" + ShellStore.steamWebApiKeyMessage : "")
        Column {
            spacing: DesktopTokens.px(8)
            DesktopSettingsField {
                id: keyField
                objectName: "steamWebApiKeyField"
                width: DesktopTokens.px(260)
                echoMode: TextInput.Password
                passwordCharacter: "•"
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                placeholderText: qsTr("Steam Web API key")
                Accessible.name: placeholderText
                onEditingFinished: ShellStore.setSteamWebApiKey(text)
                onAccepted: root.search()
            }
            DesktopSettingsButton {
                id: keyLink
                objectName: "steamWebApiKeyLink"
                compact: true
                text: qsTr("Get a free key from Steam")
                onClicked: Qt.openUrlExternally("https://steamcommunity.com/dev/apikey")
            }
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: !root.compact; glyph: root.compact ? "" : "controller"
        title: qsTr("Game")
        description: qsTr("Use the game's name as Steam shows it. Games that are not on Steam, such as World of Warcraft, are found by the name players gave their shortcut, so try the plain name.")
        DesktopSettingsField {
            id: gameField
            objectName: "steamLayoutSearchGame"
            width: DesktopTokens.px(260)
            placeholderText: qsTr("Game")
            Accessible.name: placeholderText
            onAccepted: root.search()
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: !root.compact; glyph: root.compact ? "" : "sliders"
        title: qsTr("Words in the layout's name")
        description: qsTr("Optional")
        DesktopSettingsField {
            id: wordsField
            objectName: "steamLayoutSearchWords"
            width: DesktopTokens.px(260)
            placeholderText: qsTr("Words in the layout's name")
            Accessible.name: placeholderText
            onAccepted: root.search()
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: !root.compact; glyph: root.compact ? "" : "controller"
        title: qsTr("Made for")
        DesktopSettingsSegmented {
            id: madeForChoice
            objectName: "steamLayoutSearchMadeFor"
            optionObjectNamePrefix: "steamLayoutMadeFor-"
            options: root.madeFor
            selectedIndex: Math.max(0, root.madeFor.findIndex(option => option.value === root.controllerType))
            onSelected: (index, value) => root.controllerType = String(value.value)
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: !root.compact; glyph: root.compact ? "" : "globe"
        title: SteamLayoutSearch.searching ? qsTr("Searching…") : qsTr("Find layouts")
        description: root.message
        showDivider: results.count > 0 || emptyAnswer.visible
        DesktopSettingsButton {
            id: searchButton
            objectName: "steamLayoutSearchButton"
            primary: true
            text: SteamLayoutSearch.searching ? qsTr("Searching…") : qsTr("Search")
            enabled: root.canSearch
            onClicked: root.search()
        }
    }
    Text {
        id: emptyAnswer
        objectName: "steamLayoutSearchEmpty"
        visible: SteamLayoutSearch.searched && !SteamLayoutSearch.searching && results.count === 0
            && SteamLayoutSearch.failure === ""
        x: root.compact ? 0 : DesktopTokens.settingsLabelInset
        width: parent.width - 2 * x
        topPadding: DesktopTokens.px(12)
        bottomPadding: DesktopTokens.px(12)
        text: qsTr("No public layouts were found for that game.")
        color: Theme.textMuted
        font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize; font.weight: Font.DemiBold
        wrapMode: Text.WordWrap
    }
    Repeater {
        id: results
        model: SteamLayoutSearch.results
        delegate: DesktopSettingsRow {
            id: resultRow
            required property var modelData
            required property int index
            readonly property bool isImported: root.inLibrary(modelData.id)
            readonly property bool busy: root.importingId === String(modelData.id)
            readonly property alias importButton: importButton
            objectName: "steamLayoutResult-" + index
            width: root.width; paperStyle: !root.compact; glyph: root.compact ? "" : "controller"
            title: root.plain(modelData.title !== "" ? modelData.title : modelData.id)
            description: root.plain(root.details(modelData))
            Column {
                spacing: DesktopTokens.px(6)
                DesktopSettingsButton {
                    id: importButton
                    objectName: "steamLayoutResultImport"
                    compact: true
                    text: resultRow.busy ? qsTr("Importing…") : resultRow.isImported ? qsTr("Import again") : qsTr("Import")
                    enabled: root.importingId === "" && !SteamLayouts.importing
                    onClicked: root.importResult(resultRow.modelData)
                }
                Text {
                    objectName: "steamLayoutResultImported"
                    visible: resultRow.isImported && !resultRow.busy
                    text: qsTr("Imported")
                    color: Theme.focus
                    font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize; font.weight: Font.Bold
                }
            }
            // What a layout is built on, and its author's summary, under its details.
            notes: [
                Text {
                    objectName: "steamLayoutResultNative"
                    visible: resultRow.modelData.usesNativeActions === true
                    width: parent ? parent.width : 0
                    text: qsTr("Built on the game's own Steam Input actions; back buttons, menus and trackpad bindings may do nothing here.")
                    color: DesktopTokens.flightWarning
                    font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize; font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                },
                Text {
                    objectName: "steamLayoutResultSummary"
                    visible: text !== ""
                    width: parent ? parent.width : 0
                    text: String(resultRow.modelData.summary || "")
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
            ]
        }
    }
}
