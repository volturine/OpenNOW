import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import OpenNOW

Column {
    id: page
    objectName: "desktopAboutSettings"
    required property real availableWidth
    required property var settingsScreen

    property bool confirmReset: false

    width: page.availableWidth; spacing: DesktopTokens.px(12)
    DesktopSettingsPanel {
        width: parent.width; paperStyle: true
        DesktopSettingsSection { text: qsTr("OPENNOW") }
        DesktopSettingsRow {
            width: parent.width; paperStyle: true; showDivider: false
            leadingIcon: "qrc:/qt/qml/OpenNOW/res/brand/opennow-mark.png"
            leadingIconWidth: DesktopTokens.px(30)
            title: "OpenNOW " + String(ShellStore.updaterState.currentVersion || qsTr("unknown"))
            description: String(ShellStore.updaterState.message || ShellStore.updaterState.status || qsTr("idle"))
            DesktopSettingsButton {
                objectName: "aboutOpenUpdates"
                text: qsTr("Open Updates")
                onClicked: {
                    AppController.navigate("settings-updates")
                    page.settingsScreen.selectedSection = page.settingsScreen.updatesSection
                }
            }
        }
    }
    DesktopSettingsPanel {
        width: parent.width; paperStyle: true
        DesktopSettingsSection { text: qsTr("PROJECT & DIAGNOSTICS") }
        Repeater {
            model: page.settingsScreen.projectLinks()
            delegate: DesktopSettingsRow {
                required property var modelData
                required property int index
                width: parent.width; paperStyle: true; glyph: modelData.id === "diagnostics" ? "wave" : "globe"
                title: modelData.label
                description: modelData.id === "diagnostics" ? qsTr("Generate a diagnostic report") : ""
                showDivider: index < 2
                DesktopSettingsButton { text: modelData.id === "diagnostics" ? qsTr("Export") : qsTr("Open"); onClicked: page.settingsScreen.runProjectLink(modelData) }
            }
        }
    }
    DesktopSettingsPanel {
        width: parent.width; paperStyle: true
        DesktopSettingsSection { text: qsTr("LEGAL") }
        DesktopSettingsRow {
            width: parent.width; paperStyle: true; glyph: "info"; title: qsTr("Independent client")
            description: qsTr("OpenNOW is not affiliated with, endorsed by or supported by NVIDIA. GeForce NOW is a trademark of NVIDIA Corporation. You bring your own account and subscription.")
            showDivider: false
        }
    }
    DesktopSettingsPanel {
        width: parent.width; paperStyle: true
        DesktopSettingsSection { text: qsTr("MAINTENANCE") }
        DesktopSettingsRow {
            width: parent.width; paperStyle: true; glyph: "arrows"
            title: qsTr("Replay onboarding")
            description: ShellStore.onboardingReplayError || (ShellStore.activeSession || ShellStore.streamBusy
                || ["idle", "error"].indexOf(ShellStore.streamState) < 0
                ? qsTr("End your streaming session before replaying setup.")
                : qsTr("Restart OpenNOW and walk through setup again. Your preferences are kept."))
            showDivider: false
            DesktopSettingsButton {
                objectName: "replayOnboardingButton"
                text: ShellStore.onboardingReplaying ? qsTr("Restarting…") : qsTr("Replay onboarding")
                enabled: ShellStore.onboardingReplayAvailable
                onClicked: replayConfirmation.open()
            }
        }
    }

    DesktopSettingsPanel {
        width: parent.width; paperStyle: true
        DesktopSettingsRow {
            width: parent.width; paperStyle: true; glyph: "sliders"; title: qsTr("Reset all settings")
            description: page.confirmReset
                ? qsTr("Reset only the global settings, or also every game's own stream settings?")
                : qsTr("Restore OpenNOW preferences to their defaults")
            showDivider: false
            // Cancel takes Reset's place and focus, so a repeated click or key press on Reset
            // cannot pick a reset the player has not read.
            DesktopSettingsButton {
                objectName: "resetGlobalAndGameSettings"
                visible: page.confirmReset; danger: true; text: qsTr("Reset global and per-game settings")
                onClicked: { page.confirmReset = false; resetButton.forceActiveFocus(); ShellStore.resetSettings(false) }
            }
            DesktopSettingsButton {
                objectName: "resetGlobalSettingsOnly"
                visible: page.confirmReset; danger: true; text: qsTr("Reset global settings only")
                onClicked: { page.confirmReset = false; resetButton.forceActiveFocus(); ShellStore.resetSettings(true) }
            }
            DesktopSettingsButton {
                id: resetCancel
                objectName: "resetSettingsCancel"
                visible: page.confirmReset; text: qsTr("Cancel")
                onClicked: { page.confirmReset = false; resetButton.forceActiveFocus() }
            }
            DesktopSettingsButton {
                id: resetButton
                objectName: "resetSettings"
                visible: !page.confirmReset; danger: true; text: qsTr("Reset")
                onClicked: { page.confirmReset = true; resetCancel.forceActiveFocus() }
            }
        }
    }

    Dialog {
        id: replayConfirmation
        objectName: "replayOnboardingConfirmation"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(DesktopTokens.px(520), parent.width - DesktopTokens.px(32))
        contentWidth: width - leftPadding - rightPadding
        implicitHeight: header.implicitHeight + replayCopy.implicitHeight + footer.implicitHeight
            + topPadding + bottomPadding
        padding: DesktopTokens.px(22)
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape
        title: qsTr("Replay onboarding?")
        header: Text {
            width: replayConfirmation.width
            text: replayConfirmation.title
            padding: DesktopTokens.px(22)
            bottomPadding: 0
            color: Theme.label
            font.family: Theme.bodyFont
            font.pixelSize: DesktopTokens.px(20)
            font.weight: Font.ExtraBold
            wrapMode: Text.WordWrap
        }
        background: Rectangle { radius: DesktopTokens.px(16); color: Theme.shell; border.color: Theme.seam }
        contentItem: Text {
            id: replayCopy
            width: replayConfirmation.contentWidth
            text: qsTr("OpenNOW will restart to show the introduction and setup steps. Your saved preferences and account will not be reset.")
            color: Theme.textMuted
            font.family: Theme.bodyFont
            font.pixelSize: DesktopTokens.bodySize
            wrapMode: Text.WordWrap
        }
        footer: DialogButtonBox {
            padding: DesktopTokens.px(16)
            implicitHeight: DesktopTokens.controlHeight + topPadding + bottomPadding
            background: Item {}
            DesktopSettingsButton {
                objectName: "replayOnboardingCancel"
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
            DesktopSettingsButton {
                objectName: "replayOnboardingConfirm"
                text: qsTr("Restart and replay")
                primary: true
                enabled: ShellStore.onboardingReplayAvailable
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
            }
        }
        onAccepted: ShellStore.replayOnboarding()
    }
}
