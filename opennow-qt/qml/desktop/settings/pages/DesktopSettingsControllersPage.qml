import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import OpenNOW

DesktopSettingsPanel {
    id: controlsRoot
    objectName: "desktopControllerBehaviorSettings"
    required property real availableWidth
    required property var settingsScreen
    property bool findingLayouts: false

    function controllerGlyph(controller) {
        return controller && (controller.family === "playstation" || controller.family === "xbox")
            ? controller.family : "controller"
    }

    function batteryLabel(controller) {
        const percent = Number(controller.batteryPercent)
        const hasPercent = Number.isFinite(percent) && percent >= 0 && percent <= 100
        switch (controller.powerState) {
        case "charging": return hasPercent ? qsTr("Charging · %1%").arg(percent) : qsTr("Charging")
        case "charged": return qsTr("Fully charged")
        case "noBattery": return qsTr("Wired power")
        case "onBattery": return hasPercent ? qsTr("Battery %1%").arg(percent) : qsTr("On battery")
        default: return qsTr("Battery unavailable")
        }
    }

    width: controlsRoot.availableWidth; paperStyle: true
    DesktopSettingsSection { text: qsTr("CONTROLLERS") }
    DesktopSettingsRow {
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Controller input")
        description: qsTr("%1 CONNECTED").arg(AppController.controllerCount)
        DesktopSettingsToggle { checked: controlsRoot.settingsScreen.boolSetting("controllerMode",true); onValueChangedByUser: value => controlsRoot.settingsScreen.setSetting("controllerMode",value) }
    }
    DesktopSettingsChoice {
        objectName: "controllerSourceChoice"
        width: parent.width
        title: qsTr("Controller input source")
        description: qsTr("Choose one device as Player 1 if a controller appears twice. Selection lasts until app restart; select again after reconnecting.")
        glyph: current ? current.glyph || "controller" : "controller"
        items: [{value: 0, label: qsTr("All controllers (multiplayer)")}].concat(
            ControllerInput.availableControllers.map(controller => ({
                value: controller.instanceId,
                label: qsTr("Device %1 · %2").arg(controller.slot).arg(controller.name),
                glyph: controlsRoot.controllerGlyph(controller),
                detail: controlsRoot.batteryLabel(controller)
            })))
        value: ControllerInput.inputControllerId
        valueLabel: current ? current.label : qsTr("Selected controller disconnected")
        onSelected: value => ControllerInput.inputControllerId = Number(value)
    }
    Repeater {
        model: ControllerInput.controllers
        delegate: DesktopSettingsRow {
            required property var modelData
            objectName: "controllerRow-" + modelData.instanceId
            width: parent.width; paperStyle: true
            glyph: controlsRoot.controllerGlyph(modelData); title: modelData.name
            description: qsTr("Player %1").arg(modelData.slot) + " · " + controlsRoot.batteryLabel(modelData)
            DesktopSettingsButton { text: "P" + modelData.slot; onClicked: AppController.navigate("joining") }
        }
    }
    DesktopSettingsRow {
        visible: ControllerInput.controllers.length === 0; width: parent.width; paperStyle: true; glyph: "controller"
        title: qsTr("No controllers connected"); description: qsTr("Connect a controller to assign a player")
        DesktopSettingsButton { text: qsTr("Controller order"); onClicked: AppController.navigate("joining") }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Swap A and B in games")
        description: qsTr("Reverse the A and B inputs sent to the game.")
        DesktopSettingsToggle {
            objectName: "swapControllerABToggle"
            Accessible.name: qsTr("Swap A and B in games")
            checked: controlsRoot.settingsScreen.boolSetting("swapControllerAB", false)
            onValueChangedByUser: value => controlsRoot.settingsScreen.setSetting("swapControllerAB", value)
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Left stick dead zone")
        description: qsTr("Ignore stick drift during gameplay. Default: 5%. The remaining travel is rescaled to full range.")
        DesktopSettingsSlider {
            objectName: "controllerLeftStickDeadzoneSlider"
            from: 0; to: 50; stepSize: 1
            value: Number(controlsRoot.settingsScreen.valueSetting("controllerLeftStickDeadzone", 5))
            onCommitted: value => controlsRoot.settingsScreen.setSetting("controllerLeftStickDeadzone", value)
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Right stick dead zone")
        description: qsTr("Ignore stick drift during gameplay. Default: 5%. Set to 0% to leave dead zones to the game.")
        DesktopSettingsSlider {
            objectName: "controllerRightStickDeadzoneSlider"
            from: 0; to: 50; stepSize: 1
            value: Number(controlsRoot.settingsScreen.valueSetting("controllerRightStickDeadzone", 5))
            onCommitted: value => controlsRoot.settingsScreen.setSetting("controllerRightStickDeadzone", value)
        }
    }
    DesktopSettingsRow {
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Controller vibration")
        description: qsTr("Scale game vibration on supported controllers. Set to 0% to disable.")
        DesktopSettingsSlider {
            objectName: "controllerVibrationIntensitySlider"
            from: 0; to: 100; stepSize: 1
            value: Number(controlsRoot.settingsScreen.valueSetting("controllerVibrationIntensity", 100))
            onCommitted: value => controlsRoot.settingsScreen.setSetting("controllerVibrationIntensity", value)
        }
    }
    DesktopSettingsRow { width: parent.width; paperStyle: true; glyph: "globe"; title: qsTr("Gyroscope"); description: qsTr("Motion aiming on supported pads")
        DesktopSettingsToggle { checked: controlsRoot.settingsScreen.boolSetting("enableGyroscopeControls",false); onValueChangedByUser: value => controlsRoot.settingsScreen.setSetting("enableGyroscopeControls",value) }
    }
    FileDialog {
        id: layoutFileDialog
        title: qsTr("Choose a Steam Input layout file")
        fileMode: FileDialog.OpenFile
        onAccepted: SteamLayouts.importFile(selectedFile)
    }
    Connections {
        target: SteamLayouts
        function onLayoutImported() { steamLayoutReference.text = "" }
    }
    DesktopSettingsRow {
        objectName: "steamLayoutsRow"
        width: parent.width; paperStyle: true; glyph: "controller"; title: qsTr("Steam layouts")
        description: qsTr("Import community layouts made for Steam Input and pick one per controller in the stream menu")
        Row {
            spacing: DesktopTokens.px(10)
            DesktopSettingsField {
                id: steamLayoutReference
                objectName: "steamLayoutReference"
                width: DesktopTokens.px(220)
                placeholderText: qsTr("Steam layout link or ID")
                Accessible.name: placeholderText
            }
            DesktopSettingsButton {
                objectName: "steamLayoutImport"
                text: qsTr("Import")
                enabled: SteamLayouts.workshopId(steamLayoutReference.text) !== "" && !SteamLayouts.importing
                onClicked: SteamLayouts.importFromSteam(steamLayoutReference.text)
            }
            DesktopSettingsButton {
                objectName: "steamLayoutImportFile"
                text: qsTr("Import a file…")
                enabled: !SteamLayouts.importing
                onClicked: layoutFileDialog.open()
            }
        }
    }
    Item {
        width: parent.width
        visible: SteamLayouts.message !== ""
        height: visible ? steamLayoutMessage.implicitHeight + DesktopTokens.px(12) : 0
        Text {
            id: steamLayoutMessage
            objectName: "steamLayoutMessage"
            x: DesktopTokens.settingsLabelInset
            width: parent.width - 2 * x
            text: SteamLayouts.message
            color: DesktopTokens.textMuted
            font.family: DesktopTokens.bodyFont; font.pixelSize: 11; font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
        }
    }
    DesktopSettingsRow {
        objectName: "steamLayoutSearchRow"
        width: parent.width; paperStyle: true; glyph: "globe"; title: qsTr("Find layouts for a game")
        description: qsTr("Search Steam's community layouts for a game and import one")
        expanded: controlsRoot.findingLayouts
        DesktopSettingsButton {
            objectName: "steamLayoutSearchToggle"
            text: controlsRoot.findingLayouts ? qsTr("Done") : qsTr("Find layouts")
            onClicked: controlsRoot.findingLayouts = !controlsRoot.findingLayouts
        }
    }
    DesktopSettingsDisclosure {
        objectName: "steamLayoutSearchDisclosure"
        width: parent.width
        expanded: controlsRoot.findingLayouts
        sourceComponent: DesktopSteamLayoutSearch {
            width: controlsRoot.width
            // The game being streamed, when there is one.
            initialGame: String(ControllerInput.gameTitle || "")
        }
    }
    Repeater {
        model: SteamLayouts.layouts
        delegate: Column {
            id: layoutRow
            required property var modelData
            required property int index
            property bool editing: false
            width: parent.width
            DesktopSettingsRow {
                objectName: "steamLayoutRow-" + layoutRow.index
                width: parent.width; paperStyle: true; glyph: "controller"
                title: String(layoutRow.modelData.title || "")
                description: String(layoutRow.modelData.controllerType || "").replace("controller_", "")
                expanded: layoutRow.editing
                DesktopSettingsButton {
                    objectName: "steamLayoutEdit-" + layoutRow.index
                    text: layoutRow.editing ? qsTr("Done") : qsTr("Edit controls")
                    onClicked: layoutRow.editing = !layoutRow.editing
                }
                DesktopSettingsButton {
                    objectName: "steamLayoutRemove-" + layoutRow.index
                    text: qsTr("Remove")
                    onClicked: SteamLayouts.remove(layoutRow.modelData.id)
                }
            }
            DesktopSettingsDisclosure {
                objectName: "steamLayoutControlsDisclosure-" + layoutRow.index
                width: parent.width
                expanded: layoutRow.editing
                sourceComponent: DesktopSteamLayoutControls {
                    width: layoutRow.width
                    layoutId: String(layoutRow.modelData.id)
                }
            }
        }
    }
    DesktopSettingsSection {
        objectName: "steamLayoutCalibration"
        text: qsTr("STEAM LAYOUT CALIBRATION")
        description: qsTr("These scale whichever Steam layout a controller runs, on top of its own settings. A layout does not know how fast a game moves its pointer, so set these to taste, or to match how the same layout feels in Steam. For flick stick, raise or lower the full turn until pushing the stick straight back turns the view exactly halfway round. Each controller's stick dead zones apply to layouts too.")
    }
    Repeater {
        model: [
            {key: "steamInputTrackpadMouse", title: qsTr("Trackpad pointer speed"), from: 10, to: 500, step: 10, fallback: 100, suffix: "%"},
            {key: "steamInputStickMouse", title: qsTr("Stick pointer speed"), from: 10, to: 500, step: 10, fallback: 100, suffix: "%"},
            {key: "steamInputGyro", title: qsTr("Gyro speed"), from: 10, to: 500, step: 10, fallback: 100, suffix: "%"},
            {key: "steamInputScroll", title: qsTr("Scroll speed"), from: 10, to: 500, step: 10, fallback: 100, suffix: "%"},
            {key: "steamInputFlickTurn", title: qsTr("Flick stick full turn"), from: 500, to: 20000, step: 100, fallback: 4000, suffix: ""}
        ]
        delegate: DesktopSettingsRow {
            id: calibrationRow
            required property var modelData
            width: parent.width; paperStyle: true; glyph: "controller"
            title: modelData.title
            DesktopSettingsSlider {
                objectName: calibrationRow.modelData.key + "Slider"
                accessibleName: calibrationRow.modelData.title
                from: calibrationRow.modelData.from; to: calibrationRow.modelData.to
                stepSize: calibrationRow.modelData.step
                suffix: calibrationRow.modelData.suffix
                value: Number(controlsRoot.settingsScreen.valueSetting(calibrationRow.modelData.key, calibrationRow.modelData.fallback))
                onCommitted: value => controlsRoot.settingsScreen.setSetting(calibrationRow.modelData.key, Math.round(value))
            }
        }
    }
}
