import QtQuick
import QtQuick.Controls
import OpenNOW

FocusScope {
    id: root
    objectName: "consoleGameDetailScreen"
    property var previewGame: null
    property bool initialPlatformOpen: false
    property bool libraryOptionsOpen: false
    property bool platformSheetOpen: false
    property Item focusOrigin: play
    property string focusedVariantId: ""
    property bool chipFocusLost: false
    readonly property var game: previewGame || ShellStore.selectedGame || ({ title: qsTr("Choose a game"), availableStores: [], variants: [] })
    readonly property string artwork: game.heroImageUrl || game.imageUrl || ""
    readonly property bool canLaunch: Boolean(previewGame) || !ShellStore.signedIn || ShellStore.selectedLaunchAppId() !== ""
    readonly property var variants: game.variants || []
    readonly property int selectedVariantIndex: Math.max(-1, Math.min(variants.length - 1, Number(game.selectedVariantIndex ?? 0)))
    readonly property var selectedVariant: selectedVariantIndex >= 0 ? variants[selectedVariantIndex] : null
    readonly property bool variantOwned: Boolean(selectedVariant)
        && ["MANUAL", "PLATFORM_SYNC"].indexOf(selectedVariant.libraryStatus) >= 0
    readonly property bool inlineVariants: variants.length <= 4
    readonly property var chipEntries: inlineVariants
        ? variants.map((variant, index) => ({variant: variant, index: index}))
        : (selectedVariant ? [{variant: selectedVariant, index: selectedVariantIndex}] : [])
    property bool streamSettingsOpen: false
    // "" lists the fields; a field name lists that field's choices.
    property string streamSettingsField: ""
    readonly property bool sheetOpen: libraryOptionsOpen || platformSheetOpen || ownershipSheet.opened || streamSettingsOpen
    // What the next launch of this game requests: the global settings with its overrides on top.
    readonly property var streamSettings: ShellStore.effectiveStreamSettings(root.game)
    readonly property var streamOverride: ShellStore.gameStreamOverride(root.game)
    readonly property bool streamSettingsEditable: ShellStore.gameStreamOverrideKey(root.game) !== ""
    readonly property var streamSettingsFields: ["resolution", "fps", "maxBitrateMbps"]
    onVariantsChanged: Qt.callLater(root.restoreChipFocus)
    readonly property var libraryOptions: {
        const busy = ShellStore.cloudMutationBusy
        const options = []
        const variant = root.selectedVariant
        if (variant && variant.libraryStatus === "NOT_OWNED" && ShellStore.selectedLaunchDecision.status !== "ownership_required")
            options.push({value: "own", label: qsTr("I own this game"), disabled: !ShellStore.signedIn || busy,
                detail: qsTr("Adds the %1 version to your GeForce NOW library").arg(ConsoleStores.label(variant.store))})
        options.push({value: "favorite", disabled: !ShellStore.signedIn || busy,
            label: ShellStore.isCloudFavorite(root.game) ? qsTr("Remove from GeForce NOW favorites") : qsTr("Add to GeForce NOW favorites")})
        if (root.variantOwned) {
            options.push({value: "remove", disabled: busy,
                label: qsTr("Remove %1 ownership").arg(ConsoleStores.label(variant.store))})
            if (variant.librarySelected !== true)
                options.push({value: "select", label: qsTr("Use this store version"), disabled: busy})
        }
        options.push({value: "refresh", label: qsTr("Refresh status"), disabled: !ShellStore.signedIn || busy})
        options.push({value: "accounts", label: qsTr("Game accounts"), detail: qsTr("Link stores and sync your library")})
        return options
    }

    Keys.onPressed: event => {
        if (root.sheetOpen)
            return
        if (event.key === Qt.Key_Y) {
            if (!event.isAutoRepeat)
                ShellStore.toggleFavorite(root.game)
        } else if (event.key === Qt.Key_X) {
            if (!event.isAutoRepeat && streamSettingsButton.enabled)
                root.openStreamSettings()
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!event.isAutoRepeat && play.enabled)
                play.click()
        } else if (event.key === Qt.Key_Menu) {
            if (!event.isAutoRepeat)
                root.openLibraryOptions()
        } else return
        event.accepted = true
    }

    function streamQualityLabel() {
        const resolution = String(root.streamSettings.resolution || "")
        if (!resolution)
            return "—"
        const parts = resolution.split("x")
        const height = parts.length === 2 ? Number(parts[1]) : 1440
        const named = height >= 2160 ? "4K" : height + "p"
        const fps = Number(root.streamSettings.fps || 0)
        return fps > 0 ? qsTr("%1 · %2 FPS").arg(named).arg(fps) : named
    }

    function bitrateLabel(value) {
        return qsTr("%1 Mbps").arg(Number(value || 75))
    }

    function codecLabel() {
        const codec = String(ShellStore.settings.codec || "auto").toUpperCase()
        const quality = String(ShellStore.settings.colorQuality || "")
        const bitDepth = quality.indexOf("10bit") === 0 ? qsTr("10-bit") : qsTr("8-bit")
        const chroma = quality.indexOf("444") >= 0 ? "4:4:4" : "4:2:0"
        return qsTr("%1 · %2 · %3").arg(codec).arg(bitDepth).arg(chroma)
    }

    function regionLabel() {
        return ShellStore.selectedRegionName || qsTr("Automatic region")
    }

    function selectVariant(index) {
        if (!previewGame) {
            ShellStore.selectGameVariant(index)
            return
        }
        const nextGame = Object.assign({}, previewGame)
        nextGame.selectedVariantIndex = index
        previewGame = nextGame
    }

    function focusChips() {
        const position = root.inlineVariants ? root.selectedVariantIndex : 0
        const chip = chipRepeater.itemAt(Math.max(0, Math.min(chipRepeater.count - 1, position)))
        if (chip)
            chip.forceActiveFocus()
        else if (moreStores.visible)
            moreStores.forceActiveFocus()
        else if (play.enabled)
            play.forceActiveFocus()
        else
            favoriteButton.forceActiveFocus()
    }

    function focusChip(position) {
        if (position >= chipRepeater.count) {
            if (moreStores.visible)
                moreStores.forceActiveFocus()
            return
        }
        const chip = chipRepeater.itemAt(Math.max(0, position))
        if (chip)
            chip.forceActiveFocus()
    }

    function restoreChipFocus() {
        const lost = root.chipFocusLost
        root.chipFocusLost = false
        if (root.sheetOpen || (lost && [play, favoriteButton, optionsButton, moreStores].some(item => item.activeFocus)))
            return
        if (!lost && !root.chipEntries.some((entry, position) => {
                const chip = chipRepeater.itemAt(position)
                return chip && chip.activeFocus
            }))
            return
        const next = root.chipEntries.findIndex(entry => String(entry.variant.id || entry.variant.store || "") === root.focusedVariantId)
        if (next >= 0)
            root.focusChip(next)
        else if (play.enabled)
            play.forceActiveFocus()
        else
            favoriteButton.forceActiveFocus()
    }

    function activateFocusedVariant() {
        const index = root.variants.findIndex(variant => String(variant.id || variant.store || "") === root.focusedVariantId)
        if (index >= 0)
            root.selectVariant(index)
    }

    function streamFieldTitle(field) {
        return field === "resolution" ? qsTr("Resolution") : field === "fps" ? qsTr("Frame rate") : qsTr("Bitrate")
    }

    function streamFieldText(field, value) {
        if (field === "resolution") {
            const resolution = String(value || "1920x1080")
            const item = ShellStore.resolutionItems().find(entry => entry.kind === "choice" && entry.value === resolution)
            return item ? item.label + " · " + item.detail : resolution.replace("x", "×")
        }
        return field === "fps" ? qsTr("%1 FPS").arg(Number(value || 60)) : root.bitrateLabel(value)
    }

    readonly property var streamSettingsOptions: {
        const options = root.streamSettingsFields.map(field => {
            const custom = root.streamOverride[field] !== undefined
            const value = root.streamFieldText(field, root.streamSettings[field])
            return {value: field, label: root.streamFieldTitle(field),
                detail: custom ? qsTr("Custom · %1").arg(value) : qsTr("Default · %1").arg(value)}
        })
        options.push({value: "reset", label: qsTr("Reset to defaults"),
            detail: qsTr("Use the global stream settings for this game"),
            disabled: Object.keys(root.streamOverride).length === 0})
        return options
    }

    // The field sheet starts with the global value; picking it removes the game's own value.
    readonly property var streamFieldOptions: {
        const field = root.streamSettingsField
        if (field === "")
            return []
        const globals = ShellStore.settings || ({})
        // The global frame rate can be one this game's resolution is not entitled to.
        const defaultLocked = field === "fps" && ShellStore.gameStreamDefaultFpsLocked(root.game)
        const options = [{value: undefined, label: qsTr("Use default · %1").arg(root.streamFieldText(field, globals[field])),
            detail: defaultLocked ? qsTr("Not available at this resolution") : "", disabled: defaultLocked}]
        if (field === "resolution") {
            let group = ""
            for (const item of ShellStore.resolutionItems()) {
                if (item.kind === "heading") group = item.label
                else options.push({value: item.value, label: item.label, detail: item.detail, group: group,
                    disabled: item.disabled === true})
            }
        } else if (field === "fps") {
            const locked = ShellStore.lockedFpsValues(String(root.streamSettings.resolution || ""))
            for (const value of ShellStore.canonicalFpsValues())
                options.push({value: value, label: root.streamFieldText(field, value), disabled: locked.indexOf(value) >= 0})
        } else {
            // A value set with the desktop slider stays listed so it can be seen and kept.
            const canonical = ShellStore.bitrateChoiceValues()
            const custom = root.streamOverride.maxBitrateMbps
            const values = custom === undefined || canonical.indexOf(Number(custom)) >= 0
                ? canonical : canonical.concat([Number(custom)]).sort((left, right) => left - right)
            for (const value of values)
                options.push({value: value, label: root.bitrateLabel(value)})
        }
        return options
    }

    readonly property int streamFieldCurrentIndex: {
        const value = root.streamOverride[root.streamSettingsField]
        if (value === undefined)
            return 0
        return root.streamFieldOptions.findIndex((option, index) => index > 0 && String(option.value) === String(value))
    }

    function openStreamSettings() {
        if (!root.streamSettingsEditable)
            return
        root.focusOrigin = streamSettingsButton
        root.streamSettingsField = ""
        root.streamSettingsOpen = true
    }

    function chooseStreamSetting(index) {
        const value = root.streamSettingsOptions[index].value
        if (value === "reset")
            ShellStore.resetGameStreamOverride(root.game)
        else
            root.streamSettingsField = value
    }

    function chooseStreamFieldValue(index) {
        ShellStore.setGameStreamOverrideField(root.game, root.streamSettingsField, root.streamFieldOptions[index].value)
        root.closeStreamField()
    }

    // Back on the field list, focus returns to the field just edited.
    function closeStreamField() {
        const index = root.streamSettingsFields.indexOf(root.streamSettingsField)
        root.streamSettingsField = ""
        if (index >= 0 && streamSettingsSheet.opened) {
            streamSettingsSheet.focusedIndex = index
            streamSettingsSheet.reveal(index)
        }
    }

    function openLibraryOptions() {
        root.focusOrigin = optionsButton
        root.libraryOptionsOpen = true
    }

    function closeSheets() {
        root.libraryOptionsOpen = false
        root.platformSheetOpen = false
        root.streamSettingsOpen = false
        root.streamSettingsField = ""
        const origin = root.focusOrigin
        Qt.callLater(() => { if (origin && !root.sheetOpen) origin.forceActiveFocus() })
    }

    function runLibraryOption(value) {
        root.libraryOptionsOpen = false
        if (value === "own")
            ShellStore.requestOwnershipConfirmation("add")
        else if (value === "favorite")
            ShellStore.toggleCloudFavorite(root.game)
        else if (value === "remove")
            ShellStore.requestOwnershipConfirmation("remove")
        else if (value === "select")
            ShellStore.selectPreferredVariant()
        else if (value === "refresh")
            ShellStore.refreshSelectedMetadata()
        else if (value === "accounts") {
            AppController.navigate("game-accounts")
            return
        }
        root.closeSheets()
    }

    Rectangle { anchors.fill: parent; color: Theme.shell }
    ArtworkSource {
        id: heroSource
        sourceUrl: DesktopTokens.decodeArtworkUrl(root.artwork)
        active: root.visible
    }
    Image {
        id: hero
        x: Math.round(parent.width * 0.34)
        width: parent.width - x
        height: parent.height
        source: heroSource.resolvedUrl
        onStatusChanged: heroSource.reportImageStatus(status, source)
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(Math.ceil(width), Math.ceil(height))
        asynchronous: true
        opacity: status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.heroDuration } }
    }
    Rectangle {
        x: hero.x
        width: hero.width
        height: parent.height
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.shell }
            GradientStop { position: 0.32; color: Qt.rgba(Theme.shell.r, Theme.shell.g, Theme.shell.b, 0.55) }
            GradientStop { position: 0.6; color: "transparent" }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 280
        gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: Qt.rgba(Theme.shell.r, Theme.shell.g, Theme.shell.b, 0.9) }
        }
    }

    Column {
        id: heroCopy
        x: 120; y: 199
        width: 860
        spacing: -2
        Text {
            width: parent.width
            text: [root.game.publisherName || root.game.developerName || ""].concat(
                (root.game.genres || []).slice(0, 2).map(genre => DesktopTokens.genreLabel(genre)))
                .filter(Boolean).join(" · ").toUpperCase()
            visible: text !== ""
            elide: Text.ElideRight
            color: Theme.textMuted
            font.family: Theme.monoFont
            font.pixelSize: 15
            font.weight: Font.DemiBold
            font.letterSpacing: 1.8
        }
        Text {
            objectName: "consoleGameDetailTitle"
            width: parent.width
            text: String(root.game.title || "")
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Theme.label
            font.family: Theme.displayFont
            font.pixelSize: 88
            font.weight: Font.Black
            font.letterSpacing: -2.64
            lineHeight: 0.75
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            width: 760
            topPadding: 2
            text: String(root.game.longDescription || root.game.description || root.game.shortDescription || "")
            visible: text !== ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.family: Theme.bodyFont
            font.pixelSize: 20
            font.weight: Font.DemiBold
            lineHeight: 1.1
        }
    }

    Column {
        x: 120
        y: Math.max(476, heroCopy.y + heroCopy.height + 56)
        width: 1180
        spacing: 13

        Text {
            visible: root.variants.length > 0
            text: qsTr("PLAY ON")
            color: Theme.textMuted
            font.family: Theme.monoFont
            font.pixelSize: 14
            font.weight: Font.DemiBold
            font.letterSpacing: 1.68
        }
        Row {
            id: chipRow
            visible: root.variants.length > 0
            spacing: 12
            Repeater {
                id: chipRepeater
                model: root.chipEntries.length
                onItemRemoved: (index, item) => {
                    if (item.activeFocus) {
                        root.chipFocusLost = true
                        Qt.callLater(root.restoreChipFocus)
                    }
                }
                ItemDelegate {
                    id: chip
                    required property int index
                    readonly property var entry: root.chipEntries[index] || ({variant: {}, index: -1})
                    readonly property var variant: entry.variant
                    readonly property bool selectedVariant: entry.index === root.selectedVariantIndex
                    readonly property string ownership: ConsoleStores.ownership(variant)
                    objectName: "consolePlatformChip" + entry.index
                    width: chipContent.implicitWidth + 38
                    height: 72
                    padding: 0
                    focusPolicy: Qt.StrongFocus
                    onActiveFocusChanged: if (activeFocus) root.focusedVariantId = String(variant.id || variant.store || "")
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: ConsoleStores.label(variant.store)
                    Accessible.description: ConsoleStores.ownershipLabel(variant)
                    Accessible.checked: selectedVariant
                    KeyNavigation.down: play
                    Keys.onLeftPressed: root.focusChip(index - 1)
                    Keys.onRightPressed: root.focusChip(index + 1)
                    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.activateFocusedVariant() }
                    Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.activateFocusedVariant() }
                    onClicked: root.selectVariant(entry.index)
                    background: Rectangle {
                        radius: 24
                        color: chip.selectedVariant
                            ? Qt.rgba(Theme.face.r, Theme.face.g, Theme.face.b, 0.16)
                            : Qt.rgba(Theme.shell.r, Theme.shell.g, Theme.shell.b, 0.7)
                        FocusFrame { focused: chip.activeFocus; frameRadius: 24 }
                    }
                    contentItem: Item {
                        Row {
                            id: chipContent
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 14
                            ConsoleStoreMark {
                                anchors.verticalCenter: parent.verticalCenter
                                store: chip.variant.store || ""
                                markSize: 42
                            }
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: -1
                                Text {
                                    text: ConsoleStores.label(chip.variant.store)
                                    color: Theme.label
                                    font.family: Theme.displayFont
                                    font.pixelSize: 19
                                    font.weight: Font.Black
                                }
                                Text {
                                    text: ConsoleStores.ownershipLabel(chip.variant)
                                    color: chip.ownership === "owned"
                                        ? (Theme.lightMode ? Qt.darker(Theme.mint, 2.2) : Theme.mint) : Theme.textMuted
                                    font.family: Theme.bodyFont
                                    font.pixelSize: 15
                                    font.weight: Font.Bold
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: chip.selectedVariant
                                text: "✓"
                                color: Theme.mint
                                font.pixelSize: 22
                                font.weight: Font.Black
                            }
                        }
                    }
                }
            }
            ItemDelegate {
                id: moreStores
                objectName: "consolePlatformMore"
                visible: !root.inlineVariants
                width: moreLabel.implicitWidth + 48
                height: 72
                padding: 0
                focusPolicy: Qt.StrongFocus
                Accessible.role: Accessible.Button
                Accessible.name: moreLabel.text
                KeyNavigation.down: play
                Keys.onLeftPressed: root.focusChip(chipRepeater.count - 1)
                Keys.onReturnPressed: event => { if (!event.isAutoRepeat) clicked() }
                Keys.onEnterPressed: event => { if (!event.isAutoRepeat) clicked() }
                onClicked: {
                    root.focusOrigin = moreStores
                    root.platformSheetOpen = true
                }
                background: Rectangle {
                    radius: 24
                    color: Qt.rgba(Theme.shell.r, Theme.shell.g, Theme.shell.b, 0.7)
                    FocusFrame {
                        focused: moreStores.activeFocus || root.platformSheetOpen
                        parked: root.platformSheetOpen
                        frameRadius: 24
                    }
                }
                contentItem: Item {
                    Text {
                        id: moreLabel
                        anchors.centerIn: parent
                        text: qsTr("All %1 stores ›").arg(root.variants.length)
                        color: Theme.label
                        font.family: Theme.displayFont
                        font.pixelSize: 19
                        font.weight: Font.Black
                    }
                }
            }
        }
        Text {
            width: 900
            text: ShellStore.readinessNotice(root.game)
            visible: text !== ""
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: Theme.lightMode ? Qt.darker(Theme.yellow, 2.2) : Theme.yellow
            font.family: Theme.bodyFont
            font.pixelSize: 17
            font.weight: Font.DemiBold
        }
        Item { width: 1; height: 34 }
        Row {
            spacing: 14
            ConsoleActionButton {
                id: play
                objectName: "consolePlayButton"
                text: ShellStore.selectedGameActionLabel()
                glyph: "A"
                primary: true
                cornerRadius: height / 2
                rightPadding: 36
                labelSize: 24
                glyphSize: 34
                enabled: root.canLaunch && !ShellStore.cloudMutationBusy
                KeyNavigation.right: favoriteButton
                Keys.onUpPressed: root.focusChips()
                onClicked: {
                    root.focusOrigin = play
                    if (!root.previewGame)
                        ShellStore.activateSelectedGame()
                }
                Component.onCompleted: forceActiveFocus()
            }
            ConsoleActionButton {
                id: favoriteButton
                objectName: "consoleFavoriteButton"
                text: ShellStore.isFavorite(root.game) ? qsTr("Remove from Home") : qsTr("Pin to Home")
                glyph: "Y"
                cornerRadius: height / 2
                rightPadding: 28
                labelSize: 20
                labelWeight: Font.ExtraBold
                glyphSize: 30
                contentSpacing: 12
                KeyNavigation.left: play
                KeyNavigation.right: optionsButton
                Keys.onUpPressed: root.focusChips()
                onClicked: ShellStore.toggleFavorite(root.game)
            }
            ConsoleActionButton {
                id: optionsButton
                objectName: "consoleLibraryOptionsButton"
                text: qsTr("Library options")
                glyph: "MENU"
                cornerRadius: height / 2
                rightPadding: 28
                labelSize: 20
                labelWeight: Font.ExtraBold
                glyphSize: 30
                contentSpacing: 12
                currentItem: root.libraryOptionsOpen
                KeyNavigation.left: favoriteButton
                KeyNavigation.right: streamSettingsButton
                Keys.onUpPressed: root.focusChips()
                onClicked: root.openLibraryOptions()
            }
            ConsoleActionButton {
                id: streamSettingsButton
                objectName: "consoleStreamSettingsButton"
                text: qsTr("Stream settings")
                glyph: "X"
                cornerRadius: height / 2
                rightPadding: 28
                labelSize: 20
                labelWeight: Font.ExtraBold
                glyphSize: 30
                contentSpacing: 12
                enabled: root.streamSettingsEditable
                currentItem: root.streamSettingsOpen
                Accessible.description: Object.keys(root.streamOverride).length
                    ? qsTr("This game has its own stream settings") : qsTr("This game uses the global stream settings")
                KeyNavigation.left: optionsButton
                Keys.onUpPressed: root.focusChips()
                onClicked: root.openStreamSettings()
            }
        }
        Text {
            objectName: "cloudLibraryStatus"
            width: 900
            text: I18n.source(ShellStore.cloudMutationMessage || ShellStore.selectedLaunchDecision.message || "", I18n.revision)
            visible: text !== ""
            wrapMode: Text.WordWrap
            color: ShellStore.cloudMutationState === "unconfirmed" ? Theme.coral : Theme.textMuted
            font.family: Theme.bodyFont
            font.pixelSize: 17
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }

    GlassPanel {
        id: requestsCard
        x: root.width - width - 96
        y: 470
        width: 472
        height: requestsColumn.implicitHeight + 58
        panelRadius: 32
        strong: true
        Column {
            id: requestsColumn
            x: 29; y: 29
            width: parent.width - 58
            spacing: 16
            Item {
                width: parent.width
                height: 18
                Text {
                    id: requestsTitle
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("NEXT LAUNCH REQUESTS")
                    color: Theme.textMuted
                    font.family: Theme.monoFont
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.56
                }
                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Settings → Streaming")
                    color: Theme.textMuted
                    font.family: Theme.bodyFont
                    font.pixelSize: 15
                    font.weight: Font.ExtraBold
                    Accessible.role: Accessible.Link
                    Accessible.name: qsTr("Open streaming settings")
                    TapHandler { onTapped: AppController.navigate("settings-streaming") }
                }
            }
            Column {
                width: parent.width
                spacing: 10
                Repeater {
                    model: [
                        {label: qsTr("Picture"), value: root.streamQualityLabel(), region: false,
                            custom: root.streamOverride.resolution !== undefined || root.streamOverride.fps !== undefined},
                        {label: qsTr("Bitrate"), value: root.bitrateLabel(root.streamSettings.maxBitrateMbps), region: false,
                            custom: root.streamOverride.maxBitrateMbps !== undefined},
                        {label: qsTr("Codec"), value: root.codecLabel(), region: false, custom: false},
                        {label: qsTr("Region"), value: root.regionLabel(), region: true, custom: false}
                    ]
                    Item {
                        required property var modelData
                        width: requestsColumn.width
                        height: 24
                        Accessible.role: Accessible.StaticText
                        Accessible.name: modelData.label + ": " + modelData.value
                            + (modelData.custom ? " · " + qsTr("Custom for this game") : "")
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: Theme.textMuted
                            font.family: Theme.bodyFont
                            font.pixelSize: 19
                            font.weight: Font.Bold
                        }
                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            Rectangle {
                                visible: modelData.region
                                anchors.verticalCenter: parent.verticalCenter
                                width: 9; height: 9; radius: 4.5; color: Theme.mint
                            }
                            Rectangle {
                                objectName: "consoleRequestCustomTag"
                                visible: modelData.custom
                                anchors.verticalCenter: parent.verticalCenter
                                width: customTag.implicitWidth + 16; height: 22; radius: 11
                                color: Qt.rgba(Theme.focus.r, Theme.focus.g, Theme.focus.b, 0.14)
                                border.width: 1
                                border.color: Qt.rgba(Theme.focus.r, Theme.focus.g, Theme.focus.b, 0.5)
                                Text {
                                    id: customTag
                                    anchors.centerIn: parent
                                    text: qsTr("CUSTOM")
                                    color: Theme.lightMode ? Theme.label : Theme.focus
                                    font.family: Theme.monoFont
                                    font.pixelSize: 12
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1.2
                                }
                            }
                            Text {
                                text: modelData.value
                                color: Theme.label
                                font.family: Theme.bodyFont
                                font.pixelSize: 19
                                font.weight: Font.ExtraBold
                            }
                        }
                    }
                }
            }
            Text {
                width: parent.width
                text: qsTr("The rig decides the final stream. These are requests, shown before launch only.")
                wrapMode: Text.WordWrap
                color: Theme.textMuted
                font.family: Theme.bodyFont
                font.pixelSize: 15
                font.weight: Font.DemiBold
                lineHeight: 1.03
            }
        }
    }

    AppChrome {
        anchors.fill: parent
        title: ""
        currentRoute: "home"
        navVisible: false
        leftHints: [{glyph: "B", label: qsTr("Back")}]
        rightHints: [{glyph: "X", label: streamSettingsButton.text}, {glyph: "Y", label: favoriteButton.text}, {glyph: "A", label: play.text}]
        onRouteRequested: route => AppController.navigate(route)
    }

    ConsoleChoiceSheet {
        objectName: "consoleLibraryOptionsSheet"
        anchors.fill: parent
        opened: root.libraryOptionsOpen
        eyebrow: qsTr("LIBRARY")
        title: qsTr("Library options")
        description: String(root.game.title || "")
        currentIndex: -1
        options: root.libraryOptions
        onChosen: index => root.runLibraryOption(root.libraryOptions[index].value)
        onDismissed: root.closeSheets()
    }

    ConsoleChoiceSheet {
        objectName: "consolePlatformSheet"
        anchors.fill: parent
        opened: root.platformSheetOpen
        eyebrow: qsTr("PLAY ON")
        title: qsTr("Choose a store")
        description: String(root.game.title || "")
        currentIndex: root.selectedVariantIndex
        options: root.variants.map(variant => ({label: ConsoleStores.label(variant.store), value: String(variant.id || ""),
            detail: ConsoleStores.ownershipLabel(variant)}))
        onChosen: index => {
            root.selectVariant(index)
            root.closeSheets()
        }
        onDismissed: root.closeSheets()
    }

    ConsoleChoiceSheet {
        id: streamSettingsSheet
        objectName: "consoleGameStreamSettingsSheet"
        anchors.fill: parent
        opened: root.streamSettingsOpen && root.streamSettingsField === ""
        eyebrow: qsTr("STREAM SETTINGS FOR THIS GAME")
        title: String(root.game.title || "")
        description: Object.keys(root.streamOverride).length
            ? qsTr("Custom for this game. Codec, color, HDR and region follow the global settings.")
            : qsTr("Using the global settings. Changes here apply to this game only.")
        currentIndex: -1
        options: root.streamSettingsOptions
        chooseText: qsTr("Change")
        dismissText: qsTr("Close")
        onChosen: index => root.chooseStreamSetting(index)
        onDismissed: root.closeSheets()
    }

    ConsoleChoiceSheet {
        objectName: "consoleGameStreamFieldSheet"
        anchors.fill: parent
        opened: root.streamSettingsOpen && root.streamSettingsField !== ""
        eyebrow: qsTr("STREAM SETTINGS FOR THIS GAME")
        title: root.streamSettingsField !== "" ? root.streamFieldTitle(root.streamSettingsField) : ""
        description: String(root.game.title || "")
        currentIndex: root.streamFieldCurrentIndex
        options: root.streamFieldOptions
        onChosen: index => root.chooseStreamFieldValue(index)
        onDismissed: root.closeStreamField()
    }

    ConsoleWarningSheet {
        id: ownershipSheet
        objectName: "cloudOwnershipConfirmation"
        safeButtonObjectName: "cloudOwnershipCancel"
        actionButtonObjectName: "cloudOwnershipConfirm"
        readonly property var target: ShellStore.ownershipConfirmation
        readonly property bool removing: target !== null && target !== undefined && target.action === "remove"
        anchors.fill: parent
        opened: target !== null && target !== undefined
        eyebrow: qsTr("LIBRARY")
        title: removing ? qsTr("Remove this store version?") : qsTr("Do you already own this game?")
        message: !opened ? ""
            : removing
                ? qsTr("Remove the %1 version from your GeForce NOW library? This does not uninstall the game or revoke your license. A later store sync may restore it.").arg(ConsoleStores.label(target.store))
                : qsTr("This adds the %1 version to your GeForce NOW library. It does not buy the game or grant a license. You must already own it on %1.").arg(ConsoleStores.label(target.store))
        safeText: qsTr("Cancel")
        actionText: removing ? qsTr("Remove ownership") : qsTr("Confirm existing ownership")
        danger: removing
        onSafeRequested: ShellStore.ownershipConfirmation = null
        onActionRequested: ShellStore.confirmOwnership()
        onOpenedChanged: if (!opened) root.closeSheets()
    }

    Component.onCompleted: {
        if (initialPlatformOpen) {
            Qt.callLater(root.focusChips)
            if (!root.inlineVariants) {
                root.focusOrigin = moreStores
                root.platformSheetOpen = true
            }
        }
    }
}
