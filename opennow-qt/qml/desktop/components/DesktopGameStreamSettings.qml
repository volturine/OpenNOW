import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import OpenNOW

// The game details modal's stream settings face, shown in place of the details. Each row shows
// the value the next launch of this game requests; edits are saved as this game's overrides and
// never change the global settings. A field the game does not override follows the global value.
Item {
    id: root
    objectName: "gameStreamSettings"
    property var game: null
    property string playText: ""
    property bool playEnabled: false
    signal backRequested()
    signal playRequested()
    signal globalSettingsRequested()
    implicitHeight: content.implicitHeight + DesktopTokens.px(48)

    readonly property var globals: ShellStore.settings || ({})
    readonly property var override: ShellStore.gameStreamOverride(root.game)
    readonly property bool custom: Object.keys(root.override).length > 0
    readonly property var effective: ShellStore.effectiveStreamSettings(root.game)
    readonly property string resolution: String(root.effective.resolution || "1920x1080")
    readonly property int fps: Number(root.effective.fps || 60)
    readonly property real bitrate: Number(root.effective.maxBitrateMbps || 75)

    function focusBack() { backButton.forceActiveFocus() }
    function isCustom(field) { return root.override[field] !== undefined }
    function setField(field, value) { ShellStore.setGameStreamOverrideField(root.game, field, value) }
    function rowNote(field, globalText) {
        return root.isCustom(field) ? qsTr("Custom for this game · default %1").arg(globalText)
            : qsTr("Using default · %1").arg(globalText)
    }
    function resolutionText(value) {
        const resolution = String(value || "1920x1080")
        const item = ShellStore.resolutionItems().find(entry => entry.kind === "choice" && entry.value === resolution)
        return item ? item.label : resolution.replace("x", "×")
    }
    function fpsText(value) { return qsTr("%1 FPS").arg(Number(value || 60)) }
    function bitrateText(value) { return qsTr("%1 Mbps").arg(Number(value || 75)) }

    component UseDefaultButton: DesktopSettingsButton {
        compact: true
        text: qsTr("Use default")
    }

    Column {
        id: content
        x: DesktopTokens.px(24); y: DesktopTokens.px(24)
        width: parent.width - DesktopTokens.px(48)
        spacing: DesktopTokens.px(18)
        RowLayout {
            objectName: "gameStreamSettingsHeader"
            width: parent.width
            spacing: DesktopTokens.px(14)
            DesktopButton {
                id: backButton
                objectName: "gameStreamSettingsBack"
                Layout.preferredHeight: DesktopTokens.px(44)
                font.pixelSize: DesktopTokens.captionSize
                leftPadding: DesktopTokens.px(12); rightPadding: DesktopTokens.px(16)
                themedGlyph: "back"; text: qsTr("Back")
                Accessible.name: qsTr("Back to game details")
                onClicked: root.backRequested()
            }
            ColumnLayout {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                spacing: DesktopTokens.px(2)
                Text {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: qsTr("STREAM SETTINGS")
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.smallSize
                    font.weight: Font.ExtraBold; font.letterSpacing: 1.2
                }
                Text {
                    objectName: "gameStreamSettingsTitle"
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    text: root.game ? String(root.game.title || qsTr("Game")) : qsTr("Game")
                    elide: Text.ElideRight
                    color: Theme.label
                    font.family: Theme.displayFont; font.pixelSize: DesktopTokens.px(22); font.weight: Font.Black
                }
            }
            DesktopButton {
                objectName: "gameStreamSettingsPlay"
                Layout.preferredHeight: DesktopTokens.px(44)
                font.pixelSize: DesktopTokens.captionSize
                leftPadding: DesktopTokens.px(16); rightPadding: DesktopTokens.px(18)
                primary: true; glyph: "desktop-play.svg"; text: root.playText
                enabled: root.playEnabled
                onClicked: root.playRequested()
            }
            DesktopGameDetailToggles {
                objectName: "gameStreamSettingsToggles"
                game: root.game
                settingsOpen: true
                buttonSize: DesktopTokens.px(44)
                favoriteButton.objectName: "gameStreamSettingsFavorite"
                settingsButton.objectName: "gameStreamSettingsToggle"
                onSettingsToggled: root.backRequested()
            }
        }
        RowLayout {
            width: parent.width
            spacing: DesktopTokens.px(10)
            Text {
                Layout.fillWidth: true; Layout.minimumWidth: 0
                text: qsTr("Saved for this game only and used on its next launch.")
                wrapMode: Text.WordWrap
                color: Theme.textMuted
                font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize
            }
            Rectangle {
                objectName: "gameStreamSettingsBadge"
                implicitWidth: badgeText.implicitWidth + DesktopTokens.px(26)
                implicitHeight: DesktopTokens.px(22)
                radius: height / 2
                color: root.custom ? Qt.rgba(Theme.focus.r, Theme.focus.g, Theme.focus.b, 0.12) : DesktopTokens.raised
                border.width: 1
                border.color: root.custom ? Qt.rgba(Theme.focus.r, Theme.focus.g, Theme.focus.b, 0.45) : Theme.seam
                Accessible.role: Accessible.StaticText
                Accessible.name: badgeText.text
                Rectangle {
                    x: DesktopTokens.px(9); anchors.verticalCenter: parent.verticalCenter
                    width: DesktopTokens.px(6); height: width; radius: width / 2
                    color: root.custom ? Theme.focus : Theme.textMuted
                }
                Text {
                    id: badgeText
                    x: DesktopTokens.px(20); anchors.verticalCenter: parent.verticalCenter
                    text: root.custom ? qsTr("CUSTOM FOR THIS GAME") : qsTr("USING DEFAULTS")
                    color: root.custom && !Theme.lightMode ? Theme.focus : root.custom ? Theme.label : Theme.textMuted
                    font.family: Theme.monoFont; font.pixelSize: DesktopTokens.tinySize; font.weight: Font.Bold; font.letterSpacing: 1
                }
            }
            DesktopSettingsButton {
                objectName: "gameStreamSettingsReset"
                compact: true
                enabled: root.custom
                text: qsTr("Reset to defaults")
                Accessible.description: qsTr("Removes this game's own stream settings so it follows the global settings again")
                onClicked: {
                    // Resetting disables this button; keep keyboard focus on a visible control.
                    root.focusBack()
                    ShellStore.resetGameStreamOverride(root.game)
                }
            }
        }
        DesktopSettingsPanel {
            width: parent.width
            paperStyle: true
            DesktopSettingsResolution {
                id: resolutionPicker
                objectName: "gameStreamResolution"
                width: parent.width; items: ShellStore.resolutionItems()
                value: root.resolution
                badge: root.isCustom("resolution") ? qsTr("Custom") : ""
                note: root.rowNote("resolution", root.resolutionText(root.globals.resolution))
                onSelected: value => root.setField("resolution", value)
                notes: UseDefaultButton {
                    objectName: "gameStreamResolutionDefault"
                    visible: root.isCustom("resolution")
                    Accessible.name: qsTr("Use the default resolution")
                    onClicked: {
                        resolutionPicker.focusStepper()
                        root.setField("resolution", undefined)
                    }
                }
            }
            DesktopSettingsRow {
                id: frameRateRow
                objectName: "gameStreamFrameRateRow"
                width: parent.width; paperStyle: true; glyph: "speed"; title: qsTr("Frame rate")
                badge: root.isCustom("fps") ? qsTr("Custom") : ""
                // The global rate can be one this game's resolution is not entitled to.
                readonly property bool defaultLocked: ShellStore.gameStreamDefaultFpsLocked(root.game)
                description: root.isCustom("fps") && defaultLocked
                    ? qsTr("Custom for this game · default %1 is not available at this resolution").arg(root.fpsText(root.globals.fps))
                    : root.rowNote("fps", root.fpsText(root.globals.fps))
                notes: UseDefaultButton {
                    objectName: "gameStreamFrameRateDefault"
                    visible: root.isCustom("fps")
                    enabled: !frameRateRow.defaultLocked
                    Accessible.name: qsTr("Use the default frame rate")
                    onClicked: {
                        frameRateControl.focusSelectedOption()
                        root.setField("fps", undefined)
                    }
                }
                DesktopSettingsSegmented {
                    id: frameRateControl
                    objectName: "gameStreamFrameRate"
                    readonly property var canonical: ShellStore.canonicalFpsValues().map(value => String(value))
                    readonly property string current: String(root.fps)
                    options: canonical.indexOf(current) >= 0 ? canonical : [current].concat(canonical)
                    optionWidth: 50; selectedIndex: options.indexOf(current)
                    optionObjectNamePrefix: "gameStreamFps-"
                    disabledValues: ShellStore.lockedFpsValues(root.resolution)
                    disabledHint: ShellStore.lockedFpsReason(root.resolution) || qsTr("Not entitled on your current membership")
                    onSelected: (index, value) => root.setField("fps", Number(value))
                }
            }
            DesktopSettingsRow {
                objectName: "gameStreamBitrateRow"
                width: parent.width; paperStyle: true; glyph: "wave"; title: qsTr("Bitrate")
                badge: root.isCustom("maxBitrateMbps") ? qsTr("Custom") : ""
                description: root.rowNote("maxBitrateMbps", root.bitrateText(root.globals.maxBitrateMbps))
                notes: UseDefaultButton {
                    objectName: "gameStreamBitrateDefault"
                    visible: root.isCustom("maxBitrateMbps")
                    Accessible.name: qsTr("Use the default bitrate")
                    onClicked: {
                        bitrateControl.control.forceActiveFocus()
                        root.setField("maxBitrateMbps", undefined)
                    }
                }
                DesktopSettingsSlider {
                    id: bitrateControl
                    objectName: "gameStreamBitrate"
                    from: 0.22; to: 200; stepSize: 0.01; decimals: 2
                    value: root.bitrate; suffix: " Mbps"
                    accessibleName: qsTr("Bitrate for this game")
                    onCommitted: value => root.setField("maxBitrateMbps", Math.round(value * 100) / 100)
                }
            }
            DesktopSettingsRow {
                width: parent.width; paperStyle: true; glyph: "sliders"; title: qsTr("Everything else")
                description: qsTr("Codec, color, HDR, region and other stream settings follow the global settings.")
                showDivider: false
                DesktopSettingsButton {
                    objectName: "gameStreamGlobalSettings"
                    compact: true
                    text: qsTr("Global stream settings")
                    onClicked: root.globalSettingsRequested()
                }
            }
        }
    }
}
