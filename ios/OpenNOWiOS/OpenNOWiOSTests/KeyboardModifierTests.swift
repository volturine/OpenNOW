import Foundation
import GameController
import UIKit
import XCTest
@testable import OpenNOWiOS

/// Command as Ctrl and Control as the Windows key, as the Mac desktop app does, with every key
/// press and release reaching the host at once and unchanged otherwise. Physical key events cannot
/// be produced here; the bridge's GameController entry point is driven directly.
final class KeyboardModifierTests: XCTestCase {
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

    // MARK: Bridge

    func testCommandVGoesToTheGameAsCtrlV() {
        let (bridge, sink) = makeBridge()
        pressCommandV(on: bridge)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 56 m02", "up 56 m02", "up a2 m00"])
    }

    func testOtherCommandShortcutsReachTheGameAsCtrl() {
        let (bridge, sink) = makeBridge()
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyC, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyC, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 43 m02", "up 43 m02", "up a2 m00"])
    }

    /// Nothing waits: a plain V, and a V the GameController path saw without Command, go the
    /// moment they arrive, in order.
    func testEveryKeyGoesAtOnceAndInOrder() {
        let (bridge, sink) = makeBridge()
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        XCTAssertEqual(sink.events, ["down 56 m00"])
        bridge.handleHardwareKey(.keyB, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        bridge.handleHardwareKey(.keyB, pressed: false, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: NativeStreamKeyboardModifiers.shift)
        XCTAssertEqual(sink.events, ["down 56 m00", "down 42 m00", "up 56 m00", "up 42 m00", "down 56 m01"])
    }

    /// A paste leaves the keys alone: a held modifier stays held on the host and its own
    /// release still goes.
    func testAPasteDoesNotReleaseOrSwallowHeldModifiers() {
        let (bridge, sink) = makeBridge()
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        XCTAssertEqual(bridge.pasteUnicodeText("h"), 1)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "text", "up a2 m00"])
    }

    /// Both keyboard paths send, as they always have; the bridge passes each event on as is.
    func testBothPathsSendTheirOwnEvents() {
        let (bridge, sink) = makeBridge()
        let ctrl = NativeStreamKeyboardMapping(virtualKey: 0xa2, scanCode: 0x001d)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.sendKey(mapping: ctrl, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        bridge.sendKey(mapping: ctrl, pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "down a2 m02", "up a2 m00", "up a2 m00"])
    }

    func testKeyboardDiagnosticsNoteCommandWithoutNamingKeys() {
        let (bridge, _) = makeBridge()
        pressCommandV(on: bridge)
        bridge.noteUIKitKeyEvent(command: false)
        bridge.notePasteTrigger(.drawerChip)

        let report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.gameControllerKeyEvents, 4)
        XCTAssertTrue(report.gameControllerCommandSeen)
        XCTAssertEqual(report.uiKitKeyEvents, 1)
        XCTAssertFalse(report.uiKitCommandSeen)
        XCTAssertEqual(report.pasteFromDrawerChip, 1)
        XCTAssertEqual(bridge.drainKeyboardDiagnostics(), SessionKeyboardDiagnostics(), "drained")
    }

    /// The stream surface offers no paste of its own: Edit > Paste and Cmd+V are not its to take.
    func testStreamSurfaceDoesNotPaste() {
        let view = NativeStreamTouchView()
        XCTAssertFalse(view.canPerformAction(#selector(UIResponder.paste(_:)), withSender: nil))
    }

    // MARK: Helpers

    private func makeBridge() -> (NativeStreamInputBridge, KeyEventSink) {
        // Text is typed only when a test ticks it along.
        let bridge = NativeStreamInputBridge(textTicker: { _, _ in {} })
        let sink = KeyEventSink()
        bridge.sink = sink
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
