import Foundation
import GameController
import UIKit
import XCTest
@testable import OpenNOWiOS

/// Command as Ctrl, Control as the Windows key, and Cmd+V pasting the device clipboard, as the
/// Mac desktop app does. Physical key events cannot be produced here; the bridge's GameController
/// entry point and the shared filters are driven directly.
final class KeyboardPasteTests: XCTestCase {
    // MARK: Key and flag mapping

    func testGameControllerKeysSendCommandAsCtrlAndControlAsWindows() {
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(for: .leftGUI), .init(virtualKey: 0xa2, scanCode: 0x001d))
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(for: .rightGUI), .init(virtualKey: 0xa3, scanCode: 0xe01d))
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(for: .leftControl), .init(virtualKey: 0x5b, scanCode: 0xe05b))
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(for: .rightControl), .init(virtualKey: 0x5c, scanCode: 0xe05c))
    }

    func testUIKitKeysSendCommandAsCtrlAndControlAsWindows() {
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.mapping(for: .keyboardLeftGUI), .init(virtualKey: 0xa2, scanCode: 0x001d))
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.mapping(for: .keyboardRightGUI), .init(virtualKey: 0xa3, scanCode: 0xe01d))
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.mapping(for: .keyboardLeftControl), .init(virtualKey: 0x5b, scanCode: 0xe05b))
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.mapping(for: .keyboardRightControl), .init(virtualKey: 0x5c, scanCode: 0xe05c))
    }

    func testBothPathsSendTheSameKeyForEveryModifier() {
        let pairs: [(GCKeyCode, UIKeyboardHIDUsage)] = [
            (.leftControl, .keyboardLeftControl), (.leftShift, .keyboardLeftShift), (.leftAlt, .keyboardLeftAlt),
            (.leftGUI, .keyboardLeftGUI), (.rightControl, .keyboardRightControl), (.rightShift, .keyboardRightShift),
            (.rightAlt, .keyboardRightAlt), (.rightGUI, .keyboardRightGUI)
        ]
        for (gameController, uiKit) in pairs {
            XCTAssertEqual(NativeStreamKeyboardMapper.mapping(for: gameController),
                           NativeStreamUIKitKeyboardMapper.mapping(for: uiKit), "\(uiKit.rawValue)")
        }
    }

    func testCommandFlagIsCtrlAndControlFlagIsWindows() {
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.modifiers(for: .command), 0x02)
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.modifiers(for: .control), 0x08)
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.modifiers(for: [.command, .shift]), 0x03)
        XCTAssertEqual(NativeStreamUIKitKeyboardMapper.modifiers(for: [.alternate, .alphaShift]), 0x14)
        XCTAssertEqual(NativeStreamKeyboardModifiers.flags(shift: false, control: false, option: false,
                                                           command: true, capsLock: false, numLock: false), 0x02)
        XCTAssertEqual(NativeStreamKeyboardModifiers.flags(shift: false, control: true, option: false,
                                                           command: false, capsLock: false, numLock: true), 0x28)
    }

    /// Layouts store a virtual-key code; Ctrl and Windows keep their own scan codes.
    func testLayoutKeysByVirtualKeyAreUnchanged() {
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(forVirtualKey: 0xa2).scanCode, 0x001d)
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(forVirtualKey: 0xa3).scanCode, 0xe01d)
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(forVirtualKey: 0x5b).scanCode, 0xe05b)
        XCTAssertEqual(NativeStreamKeyboardMapper.mapping(forVirtualKey: 0x5c).scanCode, 0xe05c)
    }

    // MARK: Paste shortcut

    func testPasteShortcutIsCommandVAlone() {
        XCTAssertTrue(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x02))
        XCTAssertTrue(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x12), "Caps Lock")
        XCTAssertTrue(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x22), "Num Lock")
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x00))
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x03), "Cmd+Shift+V")
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x06), "Cmd+Option+V")
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x08), "Control+V")
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x56, modifiers: 0x0a), "Cmd+Control+V")
        XCTAssertFalse(NativeStreamPasteShortcut.matches(virtualKey: 0x43, modifiers: 0x02), "Cmd+C")
    }

    func testPasteKeyFilterHoldsBackPressAndReleaseOfThePastingV() {
        var filter = NativeStreamPasteKeyFilter()
        XCTAssertFalse(filter.forwards(virtualKey: 0x56, modifiers: 0x02, pressed: true, pasting: true))
        // Command may be let go first: the V release is held back whatever the flags say.
        XCTAssertFalse(filter.forwards(virtualKey: 0x56, modifiers: 0x00, pressed: false, pasting: true))
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0x00, pressed: true, pasting: true))
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0x00, pressed: false, pasting: true))
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0x02, pressed: true, pasting: false))
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0x02, pressed: false, pasting: false))
        XCTAssertTrue(filter.forwards(virtualKey: 0x43, modifiers: 0x02, pressed: true, pasting: true))
    }

    func testOnePastePerPress() {
        var gate = NativeStreamKeyboardPasteGate()
        gate.pressBegan()
        XCTAssertTrue(gate.shouldPaste(), "the system Paste command")
        XCTAssertFalse(gate.shouldPaste(), "the command repeating while V is held")
        XCTAssertFalse(gate.shouldPaste(), "the stream's own fallback after the command ran")
        gate.pressEnded()

        gate.pressBegan()
        XCTAssertTrue(gate.shouldPaste(), "the fallback when the command did not run")
        XCTAssertFalse(gate.shouldPaste())
        gate.pressEnded()

        XCTAssertTrue(gate.shouldPaste(), "Edit > Paste outside a key press")
        XCTAssertTrue(gate.shouldPaste())
    }

    func testHostModifierStateReleasesHeldKeysOnceAndSwallowsTheirPhysicalRelease() {
        var state = NativeStreamHostModifierState()
        XCTAssertTrue(state.forwards(virtualKey: 0xa2, pressed: true))
        XCTAssertTrue(state.forwards(virtualKey: 0xa0, pressed: true))
        XCTAssertTrue(state.forwards(virtualKey: 0x41, pressed: true))
        XCTAssertEqual(state.releaseForPaste(), [0xa0, 0xa2])
        XCTAssertEqual(state.releaseForPaste(), [])
        XCTAssertFalse(state.forwards(virtualKey: 0xa2, pressed: false))
        XCTAssertFalse(state.forwards(virtualKey: 0xa2, pressed: false), "the second keyboard path")
        XCTAssertTrue(state.forwards(virtualKey: 0x41, pressed: false))
        XCTAssertTrue(state.forwards(virtualKey: 0xa2, pressed: true), "a fresh press")
        XCTAssertTrue(state.forwards(virtualKey: 0xa2, pressed: false))
    }

    // MARK: Bridge

    func testCommandVPastesWithoutVAndReleasesCtrlBeforeTheText() {
        let (bridge, sink) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0x02)
        // What the stream does when the system Paste command runs.
        bridge.releaseHeldModifiersForPaste()
        bridge.sendUnicodeText("hi")
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)

        XCTAssertEqual(sink.events, ["down a2 m02", "up a2 m00", "text"])

        // The next press of Command reaches the host again.
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events.suffix(2), ["down a2 m02", "up a2 m00"])
    }

    /// Both keyboard paths send today; a modifier held on both is released once and neither
    /// physical release follows it.
    func testModifierHeldOnBothPathsIsReleasedOnce() {
        let (bridge, sink) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.sendKey(mapping: .init(virtualKey: 0xa2, scanCode: 0x001d), pressed: true, modifiers: 0x02)
        bridge.releaseHeldModifiersForPaste()
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        bridge.sendKey(mapping: .init(virtualKey: 0xa2, scanCode: 0x001d), pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "down a2 m02", "up a2 m00"])
    }

    func testCommandVGoesToTheGameAsCtrlVWithPasteOff() {
        let (bridge, sink) = makeBridge(pasteEnabled: false, focused: true)
        XCTAssertFalse(bridge.pastesOnCommandV)
        pressCommandV(on: bridge)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 56 m02", "up 56 m02", "up a2 m00"])
    }

    func testCommandVGoesToTheGameWhileATextFieldHasFocus() {
        let (bridge, sink) = makeBridge(pasteEnabled: true, focused: false)
        XCTAssertFalse(bridge.pastesOnCommandV)
        pressCommandV(on: bridge)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 56 m02", "up 56 m02", "up a2 m00"])
    }

    func testOtherCommandShortcutsReachTheGameAsCtrl() {
        let (bridge, sink) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyC, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyC, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 43 m02", "up 43 m02", "up a2 m00"])
    }

    // MARK: Stream surface

    func testStreamSurfaceOffersPasteOnlyWithPasteOn() {
        let bridge = NativeStreamInputBridge()
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        var pastes = 0
        view.onKeyboardPaste = { pastes += 1 }
        let paste = #selector(UIResponder.paste(_:))

        bridge.keyboardPasteEnabled = false
        XCTAssertFalse(view.canPerformAction(paste, withSender: nil))
        bridge.keyboardPasteEnabled = true
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
        XCTAssertFalse(view.canPerformAction(#selector(UIResponder.copy(_:)), withSender: nil))

        view.paste(nil)
        XCTAssertEqual(pastes, 1)
    }

    func testStreamSurfaceFocusFollowsFirstResponder() throws {
        let bridge = NativeStreamInputBridge()
        bridge.keyboardPasteEnabled = true
        // The app's own key window, so no other test finds a stray one key afterwards.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try XCTUnwrap(scene.windows.first(where: \.isKeyWindow))
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        XCTAssertTrue(view.isFirstResponder)
        XCTAssertTrue(bridge.pastesOnCommandV)
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertFalse(bridge.pastesOnCommandV)
    }

    // MARK: Helpers

    private func makeBridge(pasteEnabled: Bool, focused: Bool) -> (NativeStreamInputBridge, KeyEventSink) {
        let bridge = NativeStreamInputBridge()
        let sink = KeyEventSink()
        bridge.sink = sink
        bridge.keyboardPasteEnabled = pasteEnabled
        bridge.streamSurfaceFocused = focused
        return (bridge, sink)
    }

    private func pressCommandV(on bridge: NativeStreamInputBridge) {
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
    }
}

/// Records key and text packets as short strings, such as "down a2 m02" or "text".
private final class KeyEventSink: NativeStreamInputSink {
    var events: [String] = []

    func sendReliableInput(_ data: Data) {
        var bytes = [UInt8](data)
        if bytes.first == 0x23, bytes.count > 10, bytes[9] == 0x22 { bytes = Array(bytes[10...]) }
        if bytes.count >= 5, bytes[0] == 0x22, bytes[1] == 23 {
            events.append("text")
            return
        }
        guard bytes.count >= 18, bytes[0] == 3 || bytes[0] == 4 else { return }
        let virtualKey = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
        let modifiers = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
        events.append(String(format: "%@ %02x m%02x", bytes[0] == 3 ? "down" : "up", virtualKey, modifiers))
    }

    func sendPartiallyReliableInput(_ data: Data) {}
    func logInputEvent(_ message: String) {}
}
