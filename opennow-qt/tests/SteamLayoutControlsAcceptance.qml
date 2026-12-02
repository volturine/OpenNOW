import QtQuick
import OpenNOW

// Settings > Controls with an imported Steam layout: Edit controls lists every set, layer and
// source as published, and one input is given something else and put back. With
// `--steam-layout-controls-scene choice` it ends with that input's action list open.
QtObject {
    id: fixture
    property int key: 0
    property int modifiers: 0
    property int step: 0
    property Item parent: null
    property string layoutId: ""

    readonly property string layoutText: '"controller_mappings" { "title" "Acceptance Layout" "controller_type" "controller_triton"'
        + ' "actions" { "Default" { "title" "On Foot" } "Preset_1000002" { "title" "Flying" } }'
        + ' "action_layers" { "Preset_1000001" { "title" "Bumper Layer" } }'
        + ' "group" { "id" "0" "mode" "four_buttons" "inputs" {'
        + ' "button_a" { "activators" { "Full_Press" { "bindings" { "binding" "key_press SPACE, Jump" } } } }'
        + ' "button_b" { "activators" { "Full_Press" { "bindings" { "binding" "key_press B, <img src=https://example.invalid/x.png>" } } } }'
        + ' "<img src=https://example.invalid/y.png>" { "activators" { "Full_Press" { "bindings" { "binding" "key_press C" } } } }'
        + ' "button_x" { "activators" { "Full_Press" { "bindings" { "binding" "key_press 1" } } "Long_Press" { "bindings" { "binding" "key_press LEFT_CONTROL" "binding" "key_press 2" } } } } } }'
        + ' "group" { "id" "1" "mode" "switches" "inputs" {'
        + ' "left_bumper" { "activators" { "Full_Press" { "bindings" { "binding" "controller_action hold_layer 2 0 0" } } } }'
        + ' "button_escape" { "activators" { "Full_Press" { "bindings" { "binding" "controller_action CHANGE_PRESET 3 0 0" } } } }'
        + ' "button_back_right_upper" { "activators" { "Full_Press" { "bindings" { "binding" "mode_shift right_trackpad 4" } } } } } }'
        + ' "group" { "id" "2" "mode" "four_buttons" "inputs" { "button_a" { "activators" { "Full_Press" { "bindings" { "binding" "key_press 9" } } } } } }'
        + ' "group" { "id" "3" "mode" "absolute_mouse" "inputs" { "click" { "activators" { "Full_Press" { "bindings" { "binding" "mouse_button LEFT" } } } } } }'
        + ' "group" { "id" "4" "mode" "radial_menu" "name" "Mounts" "inputs" { } }'
        + ' "group" { "id" "5" "mode" "dpad" "inputs" { "dpad_north" { "activators" { "Full_Press" { "bindings" { "binding" "key_press UP_ARROW" } "settings" { "toggle" "1" } } } } } }'
        + ' "preset" { "id" "0" "name" "Default" "group_source_bindings" { "0" "button_diamond active" "1" "switch active" "3" "right_trackpad active" "4" "right_trackpad inactive modeshift" } }'
        + ' "preset" { "id" "1" "name" "Preset_1000001" "group_source_bindings" { "2" "button_diamond active" } }'
        + ' "preset" { "id" "2" "name" "Preset_1000002" "group_source_bindings" { "5" "dpad active" } } }'

    function check(ok, message) { if (!ok) throw new Error("Steam layout controls: " + message) }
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
    function inputRow(set, source, input) { return find(parent, "steamLayoutInput-" + set + "-" + source + "-" + input) }
    function publishedInput(set, source, input) {
        const section = SteamLayouts.controls(layoutId).find(item => item.set === set && item.source === source)
        return section ? section.inputs.find(item => item.input === input) : undefined
    }
    // Brings an item into the settings page's view, with a little of what is above it.
    function reveal(item, above) {
        const content = need("desktopSettingsContent")
        const position = item.mapToItem(content.contentItem, 0, 0)
        content.contentY = Math.max(0, Math.min(content.contentHeight - content.height, position.y - above))
    }

    function run(root) {
        parent = root
        layoutId = SteamLayouts.importText(layoutText)
        check(layoutId !== "", "the fixture layout imports")
        return true
    }

    readonly property var steps: [
        function() {
            const row = find(parent, "steamLayoutRow-0")
            if (!row) return false
            check(row.title === "Acceptance Layout", "the imported layout is listed")
            check(find(parent, "steamLayoutControls") === null, "the controls stay closed until asked for")
            need("steamLayoutEdit-0").clicked()
            return true
        },
        function() {
            const controls = find(parent, "steamLayoutControls")
            if (!controls || need("steamLayoutControlsDisclosure-0").revealProgress < 1) return false
            // Base sets first, then layers, each source in the pad's order; never the Steam button.
            const order = controls.sections.map(section => section.set + " " + section.source)
            check(JSON.stringify(order) === JSON.stringify(["0 button_diamond", "0 switch", "0 right_trackpad",
                "0 opennow_system", "2 dpad", "2 opennow_system", "1 button_diamond"]), "sections are " + JSON.stringify(order))
            check(find(parent, "steamLayoutSection-1-button_diamond") !== null, "the layer has its own section")
            check(inputRow(0, "opennow_system", "steam") === null, "the Steam button cannot be re-bound")
            check(inputRow(0, "opennow_system", "left_grip") !== null, "the grips can")
            check(inputRow(0, "button_diamond", "button_y") !== null, "an unused button is listed")
            check(inputRow(0, "button_diamond", "button_a").description === "Space (Jump)", "a label follows what is sent")
            check(inputRow(0, "button_diamond", "button_x").description === "1\nLong press: Ctrl+2", "every press type is told")
            check(inputRow(0, "switch", "left_bumper").description === "Hold layer Bumper Layer", "layers are named")
            check(inputRow(0, "switch", "button_escape").description === "Switch to Flying", "set changes are named")
            check(inputRow(0, "switch", "button_back_right_upper").description === "Right trackpad becomes Radial menu",
                "mode shifts name the source and mode")
            check(inputRow(0, "right_trackpad", "click").description === "Left click", "mouse buttons are named")
            check(inputRow(2, "dpad", "dpad_north").description === "Toggle: Up", "toggles are told")
            check(inputRow(0, "button_diamond", "button_y").description === "Nothing", "unbound inputs send nothing")
            const markup = inputRow(0, "button_diamond", "button_b").description
            check(markup === "B (<\u200bimg src=https://example.invalid/x.png>)", "an author's markup is shown as written: " + markup)
            // An input key the pad never reports is left out, so its markup is never a row title.
            check(JSON.stringify(controls.sections[0].inputs.map(input => input.input))
                === JSON.stringify(["button_a", "button_b", "button_x", "button_y"]), "only the pad's inputs are rows")
            check(controls.sections.every(section => section.inputs.every(input => input.input.indexOf("<") < 0)),
                "no input name carries markup")
            check(inputRow(0, "button_diamond", "<img src=https://example.invalid/y.png>") === null, "the odd input has no row")
            check(controls.inputTitle("button_diamond", "<b>x</b>") === "<\u200bb>x<\u200b/b>", "an unknown input name is plain text")
            const a = inputRow(0, "button_diamond", "button_a")
            check(a.valueLabel === "As published" && !find(a, "steamLayoutChanged").visible, "nothing is changed yet")
            reveal(a, 120)
            a.expanded = true
            return true
        },
        function() {
            const a = inputRow(0, "button_diamond", "button_a")
            if (a.revealProgress < 1) return false
            const labels = a.items.map(item => item.label)
            for (const label of ["As published", "Nothing", "Gamepad", "Home", "Scroll down", "Stream HUD", "Toggle stats",
                    "Keyboard", "Backspace", "Z", "9", "F12", "Page Down", "/"])
                check(labels.indexOf(label) >= 0, label + " is offered")
            find(a, "settingsChoice-key:81").clicked()
            return true
        },
        function() {
            const a = inputRow(0, "button_diamond", "button_a")
            check(a.replacement === "key:81" && a.valueLabel === "Key Q", "the replacement is shown")
            const changed = find(a, "steamLayoutChanged")
            check(changed.visible && changed.text === "Changed to Key Q", "the row is marked changed")
            check(publishedInput(0, "button_diamond", "button_a").override === "key:81", "the library keeps it")
            check(publishedInput(1, "button_diamond", "button_a").override === "", "the layer is untouched")
            check(inputRow(1, "button_diamond", "button_a").valueLabel === "As published", "the layer row is untouched")
            check(a.description === "Space (Jump)", "what was published is still told")
            // "As published" puts it back.
            a.expanded = true
            return true
        },
        function() {
            const a = inputRow(0, "button_diamond", "button_a")
            if (a.revealProgress < 1) return false
            find(a, "settingsChoice-").clicked()
            return true
        },
        function() {
            const a = inputRow(0, "button_diamond", "button_a")
            check(a.replacement === "" && a.valueLabel === "As published", "the published binding is back")
            check(publishedInput(0, "button_diamond", "button_a").override === "", "the library dropped it")
            // The state for the screenshots: one row changed, and with the choice scene its list open.
            SteamLayouts.setOverride(layoutId, 0, "button_diamond", "button_a", "key:81")
            check(a.replacement === "key:81", "a re-binding from elsewhere reaches the row")
            const x = inputRow(0, "button_diamond", "button_x")
            if (argument("--steam-layout-controls-scene", "") === "choice") {
                reveal(x, 40)
                x.expanded = true
            } else {
                reveal(need("steamLayoutRow-0"), 24)
            }
            return true
        },
        function() {
            const x = inputRow(0, "button_diamond", "button_x")
            return argument("--steam-layout-controls-scene", "") !== "choice" || x.revealProgress >= 1
        }
    ]

    function advance() {
        if (step >= steps.length) return 1
        const result = steps[step]()
        if (result !== false) step += 1
        return step >= steps.length ? 1 : 0
    }
}
