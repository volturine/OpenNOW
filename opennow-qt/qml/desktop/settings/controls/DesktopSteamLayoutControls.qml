import QtQuick
import OpenNOW

// What every control of an imported Steam layout does, action set by action set, with a choice
// per input to send something else instead. SteamLayouts supplies the structure; the words are
// composed here.
DesktopSettingsPanel {
    id: root
    objectName: "steamLayoutControls"
    required property string layoutId
    // The layout as published, and the player's replacements by "set|source|input".
    property var sections: []
    property var overrides: ({})
    paperStyle: true

    readonly property var padButtons: [
        {token: "a", label: "A"}, {token: "b", label: "B"}, {token: "x", label: "X"}, {token: "y", label: "Y"},
        {token: "lb", label: "LB"}, {token: "rb", label: "RB"}, {token: "lt", label: "LT"}, {token: "rt", label: "RT"},
        {token: "ls", label: qsTr("Left stick click")}, {token: "rs", label: qsTr("Right stick click")},
        {token: "back", label: qsTr("View")}, {token: "start", label: qsTr("Menu")}, {token: "guide", label: qsTr("Home")},
        {token: "up", label: qsTr("D-pad up")}, {token: "down", label: qsTr("D-pad down")},
        {token: "left", label: qsTr("D-pad left")}, {token: "right", label: qsTr("D-pad right")}
    ]
    readonly property var pointerActions: [
        {value: "mouse:left", label: qsTr("Left click")}, {value: "mouse:right", label: qsTr("Right click")},
        {value: "mouse:middle", label: qsTr("Middle click")}, {value: "wheel:up", label: qsTr("Scroll up")},
        {value: "wheel:down", label: qsTr("Scroll down")}
    ]
    readonly property var streamActions: [
        {value: "app:controls", label: qsTr("Stream HUD")}, {value: "app:stats", label: qsTr("Toggle stats")}
    ]
    // The keys offered, by Windows virtual-key code, in the iOS app's groups and order.
    readonly property var keys: {
        const keys = [[0x20, qsTr("Space")], [0x0d, qsTr("Enter")], [0x1b, qsTr("Esc")], [0x09, qsTr("Tab")],
            [0x08, qsTr("Backspace")], [0xa0, qsTr("Shift")], [0xa2, qsTr("Ctrl")], [0xa4, qsTr("Alt")]]
        for (let code = 0x41; code <= 0x5a; ++code) keys.push([code, String.fromCharCode(code)])
        for (let code = 0x30; code <= 0x39; ++code) keys.push([code, String.fromCharCode(code)])
        for (let number = 1; number <= 12; ++number) keys.push([0x6f + number, "F" + number])
        keys.push([0x26, qsTr("Up")], [0x28, qsTr("Down")], [0x25, qsTr("Left")], [0x27, qsTr("Right")],
            [0x24, qsTr("Home")], [0x23, qsTr("End")], [0x21, qsTr("Page Up")], [0x22, qsTr("Page Down")],
            [0x2d, qsTr("Insert")], [0x2e, qsTr("Delete")])
        for (const symbol of [[0xc0, "`"], [0xbd, "-"], [0xbb, "="], [0xdb, "["], [0xdd, "]"], [0xdc, "\\"],
                [0xba, ";"], [0xde, "'"], [0xbc, ","], [0xbe, "."], [0xbf, "/"]])
            keys.push(symbol)
        return keys.map(key => ({value: "key:" + key[0], label: key[1]}))
    }
    readonly property var actionItems: [{value: "", label: qsTr("As published")}, {value: "none", label: qsTr("Nothing")},
        {kind: "heading", label: qsTr("Gamepad")}]
        .concat(padButtons.map(button => ({value: "pad:" + button.token, label: button.label})))
        .concat([{kind: "heading", label: qsTr("Mouse")}], pointerActions)
        .concat([{kind: "heading", label: "OpenNOW"}], streamActions)
        .concat([{kind: "heading", label: qsTr("Keyboard")}], keys)

    // Names written by a layout's author are shown as written, never as rich text: the rows decide
    // the format from the text, and markup could make them fetch images.
    function plain(text) {
        return String(text || "").replace(/</g, "<\u200b").replace(/&/g, "&\u200b")
    }

    function refresh(structure) {
        const result = SteamLayouts.controls(layoutId)
        const replaced = {}
        for (const section of result) {
            for (const input of section.inputs) {
                if (input.override !== "") replaced[section.set + "|" + section.source + "|" + input.input] = input.override
            }
        }
        overrides = replaced
        if (structure) sections = result
    }

    // What a replacement sends, such as "Key Q" or "Gamepad LB".
    function actionTitle(token) {
        const value = String(token || "")
        if (value === "none") return qsTr("Nothing")
        if (value.indexOf("pad:") === 0) {
            const button = padButtons.find(item => "pad:" + item.token === value)
            return qsTr("Gamepad %1").arg(button ? button.label : value.slice(4))
        }
        if (value.indexOf("key:") === 0) {
            const key = keys.find(item => item.value === value)
            return qsTr("Key %1").arg(key ? key.label : value.slice(4))
        }
        const other = pointerActions.concat(streamActions).find(item => item.value === value)
        return other ? other.label : value
    }

    function sourceTitle(source) {
        switch (source) {
        case "button_diamond": return qsTr("Face buttons")
        case "dpad": return qsTr("D-pad")
        case "joystick": return qsTr("Left stick")
        case "right_joystick": return qsTr("Right stick")
        case "left_trackpad": return qsTr("Left trackpad")
        case "right_trackpad": return qsTr("Right trackpad")
        case "left_trigger": return qsTr("Left trigger")
        case "right_trigger": return qsTr("Right trigger")
        case "gyro": return qsTr("Gyro")
        case "switch": return qsTr("Bumpers, back and center buttons")
        // The Steam button always opens the stream menu here, so only the grips are listed.
        case "opennow_system": return qsTr("Grips")
        default: return source
        }
    }

    function modeTitle(mode) {
        switch (mode) {
        case "four_buttons": case "switches": return qsTr("Buttons")
        case "dpad": return qsTr("Directional pad")
        case "single_button": return qsTr("Single button")
        case "trigger": return qsTr("Trigger")
        case "joystick_move": case "gyro_to_joystick": return qsTr("Joystick")
        case "joystick_camera": return qsTr("Camera joystick")
        case "joystick_mouse": case "absolute_mouse": case "gyro_to_mouse": return qsTr("Mouse")
        case "mouse_joystick": return qsTr("Mouse-like joystick")
        case "scrollwheel": case "opennow_scroll": return qsTr("Scroll wheel")
        case "2dscroll": return qsTr("Two-way scroll")
        case "flickstick": return qsTr("Flick stick")
        case "mouse_region": return qsTr("Mouse region")
        case "radial_menu": return qsTr("Radial menu")
        case "touch_menu": return qsTr("Touch menu")
        default: return qsTr("Off")
        }
    }

    function inputTitle(source, input) {
        switch (input) {
        case "dpad_north": return qsTr("Up")
        case "dpad_south": return qsTr("Down")
        case "dpad_west": return qsTr("Left")
        case "dpad_east": return qsTr("Right")
        }
        const controls = {
            "button_diamond": {button_a: "A", button_b: "B", button_x: "X", button_y: "Y"},
            "switch": {left_bumper: qsTr("Left bumper"), right_bumper: qsTr("Right bumper"), button_menu: qsTr("View"),
                button_escape: qsTr("Menu"), button_capture: qsTr("Quick access button"),
                button_back_left_upper: "L4", button_back_left: "L5", button_back_right_upper: "R4", button_back_right: "R5"},
            "left_trigger": {edge: qsTr("Left trigger")},
            "right_trigger": {edge: qsTr("Right trigger")},
            "joystick": {click: qsTr("Left stick click"), touch: qsTr("Left stick touch")},
            "right_joystick": {click: qsTr("Right stick click"), touch: qsTr("Right stick touch")},
            "left_trackpad": {click: qsTr("Left trackpad click"), touch: qsTr("Left trackpad touch")},
            "right_trackpad": {click: qsTr("Right trackpad click"), touch: qsTr("Right trackpad touch")},
            "opennow_system": {left_grip: qsTr("Left grip"), right_grip: qsTr("Right grip")}
        }
        const known = (controls[source] || {})[input]
        if (known) return known
        const menuItem = /^touch_menu_button_(\d+)$/.exec(input)
        if (menuItem) return qsTr("Menu item %1").arg(Number(menuItem[1]) + 1)
        switch (input) {
        case "click": return qsTr("Full pull")
        case "edge": return qsTr("Outer ring")
        case "scroll_clockwise": return qsTr("Turn clockwise")
        case "scroll_counterclockwise": return qsTr("Turn counterclockwise")
        default: return plain(input)
        }
    }

    function bindingText(binding) {
        switch (binding.kind) {
        case "changeSet": return qsTr("Switch to %1").arg(plain(binding.target))
        case "holdLayer": return qsTr("Hold layer %1").arg(plain(binding.target))
        case "addLayer": return qsTr("Add layer %1").arg(plain(binding.target))
        case "removeLayer": return qsTr("Remove layer %1").arg(plain(binding.target))
        case "modeShift": return qsTr("%1 becomes %2").arg(sourceTitle(binding.source)).arg(modeTitle(binding.mode))
        case "mouse": case "wheel": case "shortcut": return binding.token !== "" ? actionTitle(binding.token) : binding.text
        default: return binding.text
        }
    }

    // What one press does as published, such as "Long press: Ctrl+1".
    function activatorSummary(activator) {
        const sends = activator.bindings.map(bindingText).join("+")
        const text = sends === "" ? qsTr("Nothing") : sends
        let summary = text
        switch (activator.kind) {
        case "full":
            if (activator.toggle) summary = qsTr("Toggle: %1").arg(text)
            else if (activator.turbo) summary = qsTr("Turbo: %1").arg(text)
            break
        case "soft": summary = qsTr("Soft press: %1").arg(text); break
        case "long": summary = qsTr("Long press: %1").arg(text); break
        case "double": summary = qsTr("Double press: %1").arg(text); break
        case "start": summary = qsTr("On press: %1").arg(text); break
        case "release": summary = qsTr("On release: %1").arg(text); break
        }
        return activator.label === "" ? summary : qsTr("%1 (%2)").arg(summary).arg(plain(activator.label))
    }

    function publishedSummary(input) {
        return input.activators.length === 0 ? qsTr("Nothing") : input.activators.map(activatorSummary).join("\n")
    }

    Component.onCompleted: refresh(true)
    Connections {
        target: SteamLayouts
        // A re-binding leaves the rows in place; a re-import may change them.
        function onOverridesChanged(id) { if (id === root.layoutId) root.refresh(false) }
        function onLayoutsChanged() { root.refresh(true) }
    }

    DesktopSettingsSection {
        text: qsTr("WHAT EACH CONTROL DOES")
        description: qsTr("A replacement is one ordinary press. It takes the place of everything the layout does with this control in this action set, including long and double presses. The Steam button always opens the stream menu and cannot be changed.")
    }
    Text {
        visible: root.sections.length === 0
        x: DesktopTokens.settingsLabelInset
        width: parent.width - 2 * x
        height: visible ? implicitHeight + DesktopTokens.px(16) : 0
        text: qsTr("This layout is no longer in the library.")
        color: Theme.textMuted
        font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize
        wrapMode: Text.WordWrap
    }
    Repeater {
        model: root.sections
        delegate: Column {
            id: sectionView
            required property var modelData
            width: parent.width
            DesktopSettingsSection {
                objectName: "steamLayoutSection-" + sectionView.modelData.set + "-" + sectionView.modelData.source
                text: sectionView.modelData.layer
                    ? qsTr("%1 (Layer) · %2").arg(root.plain(sectionView.modelData.setTitle)).arg(root.sourceTitle(sectionView.modelData.source))
                    : root.plain(sectionView.modelData.setTitle) + " · " + root.sourceTitle(sectionView.modelData.source)
            }
            DesktopSettingsRow {
                width: parent.width; paperStyle: true; glyph: "sliders"
                title: qsTr("Behaves as")
                description: sectionView.modelData.groupName === ""
                    ? root.modeTitle(sectionView.modelData.mode)
                    : root.modeTitle(sectionView.modelData.mode) + " – " + root.plain(sectionView.modelData.groupName)
            }
            Repeater {
                model: sectionView.modelData.inputs
                delegate: DesktopSettingsChoice {
                    id: inputChoice
                    required property var modelData
                    readonly property string replacement: root.overrides[sectionView.modelData.set + "|"
                        + sectionView.modelData.source + "|" + modelData.input] || ""
                    objectName: "steamLayoutInput-" + sectionView.modelData.set + "-" + sectionView.modelData.source
                        + "-" + modelData.input
                    width: parent.width
                    glyph: "controller"
                    // The note under a changed row takes the place of the line to the next one.
                    showDivider: replacement === ""
                    title: root.inputTitle(sectionView.modelData.source, modelData.input)
                    description: root.publishedSummary(modelData)
                    // The long list is only built for a row once it is opened, and then kept, so a
                    // choice is never taken away while it is being clicked.
                    property bool listed: false
                    onExpandedChanged: if (expanded) listed = true
                    items: listed ? root.actionItems : []
                    value: replacement
                    valueLabel: replacement === "" ? qsTr("As published") : root.actionTitle(replacement)
                    onSelected: value => SteamLayouts.setOverride(root.layoutId, sectionView.modelData.set,
                        sectionView.modelData.source, inputChoice.modelData.input, String(value))
                    Text {
                        objectName: "steamLayoutChanged"
                        visible: inputChoice.replacement !== ""
                        width: parent.width
                        text: qsTr("Changed to %1").arg(root.actionTitle(inputChoice.replacement))
                        color: Theme.focus
                        font.family: Theme.bodyFont; font.pixelSize: DesktopTokens.captionSize; font.weight: Font.DemiBold
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
