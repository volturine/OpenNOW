import Foundation
import GameController
import SwiftUI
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
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0x02)
        // What the stream does when the system Paste command runs.
        bridge.releaseHeldModifiersForPaste()
        bridge.pasteUnicodeText("h")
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
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.sendKey(mapping: .init(virtualKey: 0xa2, scanCode: 0x001d), pressed: true, modifiers: 0x02)
        bridge.releaseHeldModifiersForPaste()
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
        bridge.sendKey(mapping: .init(virtualKey: 0xa2, scanCode: 0x001d), pressed: false, modifiers: 0x00)
        XCTAssertEqual(sink.events, ["down a2 m02", "down a2 m02", "up a2 m00"])
    }

    func testCommandVGoesToTheGameAsCtrlVWithPasteOff() {
        let (bridge, sink, _) = makeBridge(pasteEnabled: false, focused: true)
        XCTAssertFalse(bridge.pastesOnCommandV)
        pressCommandV(on: bridge)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 56 m02", "up 56 m02", "up a2 m00"])
    }

    func testCommandVGoesToTheGameWhileATextFieldHasFocus() {
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: false, textFieldEditing: true)
        XCTAssertFalse(bridge.pastesOnCommandV)
        pressCommandV(on: bridge)
        XCTAssertEqual(sink.events, ["down a2 m02", "down 56 m02", "up 56 m02", "up a2 m00"])
    }

    func testOtherCommandShortcutsReachTheGameAsCtrl() {
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: true)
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
        var pastes: [NativeStreamPasteSource] = []
        view.onKeyboardPaste = { pastes.append($0) }
        let paste = #selector(UIResponder.paste(_:))

        bridge.keyboardPasteEnabled = false
        XCTAssertFalse(view.canPerformAction(paste, withSender: nil))
        bridge.keyboardPasteEnabled = true
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
        XCTAssertFalse(view.canPerformAction(#selector(UIResponder.copy(_:)), withSender: nil))

        view.paste(nil)
        XCTAssertEqual(pastes, [.systemPasteAction])
    }

    func testStreamSurfaceFocusFollowsFirstResponder() throws {
        let bridge = NativeStreamInputBridge()
        bridge.keyboardPasteEnabled = true
        // The app's own key window, so no other test finds a stray one key afterwards.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try XCTUnwrap(scene.windows.first(where: \.isKeyWindow))
        bridge.textFieldEditing = { true }
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        XCTAssertTrue(view.isFirstResponder)
        XCTAssertTrue(bridge.streamSurfaceFocused)
        XCTAssertTrue(bridge.pastesOnCommandV)
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertFalse(bridge.streamSurfaceFocused)
        XCTAssertFalse(bridge.pastesOnCommandV, "a text field over the stream has the keyboard")
        bridge.textFieldEditing = { false }
        XCTAssertTrue(bridge.pastesOnCommandV, "nothing that pastes itself has the keyboard")
    }

    // MARK: Key command and shared gate

    func testPasteKeyFilterHoldsBackTheVOfAPressAnotherPathPastedFor() {
        var filter = NativeStreamPasteKeyFilter()
        // No Command seen on this path, but the key command already pasted for the press.
        XCTAssertFalse(filter.forwards(virtualKey: 0x56, modifiers: 0, pressed: true, pasting: true, pastePressActive: true))
        XCTAssertFalse(filter.forwards(virtualKey: 0x56, modifiers: 0, pressed: false, pasting: true))
        // A release whose press never came this way stays away from the host.
        XCTAssertFalse(filter.forwards(virtualKey: 0x56, modifiers: 0, pressed: false, pasting: true))
        // A V the host got down always gets its release, whatever happened since.
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0, pressed: true, pasting: true))
        XCTAssertTrue(filter.forwards(virtualKey: 0x56, modifiers: 0, pressed: false, pasting: true, pastePressActive: true))
    }

    func testGateCountsOnePressAcrossPathsAndRepeats() {
        var gate = NativeStreamKeyboardPasteGate()
        XCTAssertTrue(gate.pressBegan(now: 10), "the key command")
        XCTAssertTrue(gate.shouldPaste(now: 10))
        XCTAssertFalse(gate.pressBegan(now: 10), "the stream surface seeing the same press")
        XCTAssertFalse(gate.shouldPaste(now: 10), "its fallback")
        XCTAssertFalse(gate.pressBegan(now: 10.5), "a key repeat")
        XCTAssertFalse(gate.shouldPaste(now: 10.5))
        XCTAssertTrue(gate.isPressActive(now: 10.6))
        gate.pressEnded()
        XCTAssertFalse(gate.isPressActive(now: 10.6))
        XCTAssertTrue(gate.pressBegan(now: 10.7), "the next press")
        XCTAssertTrue(gate.shouldPaste(now: 10.7))
    }

    /// Should no path report the V release, a later press still pastes.
    func testGatePressWithoutAReleaseRunsOut() {
        var gate = NativeStreamKeyboardPasteGate()
        XCTAssertTrue(gate.pressBegan(now: 0))
        XCTAssertTrue(gate.shouldPaste(now: 0))
        XCTAssertFalse(gate.isPressActive(now: NativeStreamKeyboardPasteGate.pressTimeout))
        XCTAssertTrue(gate.shouldPaste(now: NativeStreamKeyboardPasteGate.pressTimeout), "Edit > Paste")
        XCTAssertTrue(gate.pressBegan(now: NativeStreamKeyboardPasteGate.pressTimeout))
        XCTAssertTrue(gate.shouldPaste(now: NativeStreamKeyboardPasteGate.pressTimeout))
    }

    /// iOS can stop the key command's clipboard read to ask to allow the paste, with the
    /// press's GameController V queued behind it; the press then times out from the paste's end.
    func testGatePressTimesOutFromWhenThePasteFinished() {
        var gate = NativeStreamKeyboardPasteGate()
        XCTAssertTrue(gate.pressBegan(now: 0))
        XCTAssertTrue(gate.shouldPaste(now: 0))
        gate.pasteFinished(now: 5)
        XCTAssertTrue(gate.isPressActive(now: 5.5))
        XCTAssertFalse(gate.isPressActive(now: 5 + NativeStreamKeyboardPasteGate.pressTimeout))
        gate.pressEnded()
        gate.pasteFinished(now: 6)
        XCTAssertFalse(gate.isPressActive(now: 6), "Edit > Paste outside a press starts none")
    }

    func testGameControllerVQueuedBehindASlowPasteStaysAwayFromTheGame() {
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: false)
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        var pastes = 0
        // Longer than the press timeout, as when the user takes a while to allow the paste.
        view.onKeyboardPaste = { _ in
            pastes += 1
            Thread.sleep(forTimeInterval: NativeStreamKeyboardPasteGate.pressTimeout + 0.05)
        }
        view.pasteForKeyCommand()
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertEqual(pastes, 1)
        XCTAssertEqual(sink.events, [])
    }

    /// The GameController V of a Cmd+V can come before the key command begins the press.
    func testGameControllerVWaitsForAKeyCommandThatComesAfterIt() {
        let (bridge, sink, delay) = makeBridge(pasteEnabled: true, focused: false)
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        var pastes = 0
        view.onKeyboardPaste = { _ in pastes += 1 }

        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        XCTAssertEqual(delay.waits, [NativeStreamInputBridge.pasteKeyWait])
        XCTAssertEqual(sink.events, [])
        view.pasteForKeyCommand()
        XCTAssertFalse(delay.pending, "settled by the paste press")
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertEqual(pastes, 1)
        XCTAssertEqual(sink.events, [])
    }

    func testGameControllerVGoesToTheGameWhenNoPastePressBegins() {
        let (bridge, sink, delay) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        XCTAssertEqual(sink.events, [])
        XCTAssertLessThanOrEqual(NativeStreamInputBridge.pasteKeyWait, 0.05)
        delay.fire()
        XCTAssertEqual(sink.events, ["down 56 m00"])
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertEqual(sink.events, ["down 56 m00", "up 56 m00"])

        // A tap shorter than the wait goes at its release, and keys keep their order.
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyB, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertFalse(delay.pending)
        XCTAssertEqual(sink.events, [
            "down 56 m00", "up 56 m00",
            "down 56 m00", "down 42 m00", "up 56 m00",
            "down 56 m00", "up 56 m00",
        ])
    }

    func testGameControllerVDoesNotWaitWhileCommandVDoesNotPaste() {
        let (bridge, sink, delay) = makeBridge(pasteEnabled: false, focused: true)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        XCTAssertEqual(sink.events, ["down 56 m00"])
        let (shifted, shiftedSink, shiftedDelay) = makeBridge(pasteEnabled: true, focused: true)
        shifted.handleHardwareKey(.keyV, pressed: true, modifiers: NativeStreamKeyboardModifiers.shift)
        XCTAssertEqual(shiftedSink.events, ["down 56 m01"])
        XCTAssertTrue(delay.waits.isEmpty)
        XCTAssertTrue(shiftedDelay.waits.isEmpty)
    }

    /// The device case: the GameController path never sees Command, and the key command pastes.
    func testKeyCommandPressKeepsTheGameControllerVAwayFromTheGame() {
        let (bridge, sink, _) = makeBridge(pasteEnabled: true, focused: false)
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        var pastes: [NativeStreamPasteSource] = []
        view.onKeyboardPaste = { pastes.append($0) }

        view.pasteForKeyCommand()
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        view.pasteForKeyCommand()
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertEqual(pastes, [.keyCommand])
        XCTAssertEqual(sink.events, [])

        // The release ended the press: V on its own types again, and the next Cmd+V pastes.
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0)
        XCTAssertEqual(sink.events, ["down 56 m00", "up 56 m00"])
        view.pasteForKeyCommand()
        XCTAssertEqual(pastes, [.keyCommand, .keyCommand])

        let report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.commandVWithoutSurfaceFocused, 2)
        XCTAssertEqual(report.commandVWithSurfaceFocused, 0)
        XCTAssertEqual(report.gameControllerKeyEvents, 4)
        XCTAssertFalse(report.gameControllerCommandSeen)
        XCTAssertFalse(report.gameControllerCommandWithV)
    }

    func testKeyCommandDoesNothingWhileATextFieldHasTheKeyboard() {
        let (bridge, _, _) = makeBridge(pasteEnabled: true, focused: false, textFieldEditing: true)
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        var pastes = 0
        view.onKeyboardPaste = { _ in pastes += 1 }
        XCTAssertFalse(view.pastesOnCommandV)
        view.pasteForKeyCommand()
        XCTAssertEqual(pastes, 0)
    }

    func testStreamControllerOffersCommandVOnlyWhilePastingIntoTheGame() throws {
        let (bridge, _, _) = makeBridge(pasteEnabled: true, focused: false)
        let view = NativeStreamTouchView()
        view.inputBridge = bridge
        view.onKeyboardPaste = { _ in }
        let host = NativeStreamHostingController(rootView: AnyView(EmptyView()))
        host.keyboardPasteSurface = view

        let command = try XCTUnwrap(host.keyCommands?.first { $0.input == "v" })
        XCTAssertEqual(command.modifierFlags, .command)
        XCTAssertTrue(command.wantsPriorityOverSystemBehavior)
        XCTAssertEqual(command.discoverabilityTitle, "Paste into game")

        bridge.textFieldEditing = { true }
        XCTAssertNil(host.keyCommands?.first { $0.input == "v" })
        bridge.textFieldEditing = { false }
        bridge.keyboardPasteEnabled = false
        XCTAssertNil(host.keyCommands?.first { $0.input == "v" })
    }

    func testGameControllerDiagnosticsNoteCommandWithoutNamingKeys() {
        let (bridge, _, _) = makeBridge(pasteEnabled: true, focused: true)
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0)
        bridge.noteUIKitKeyEvent(command: false)
        bridge.notePasteTrigger(.systemPasteAction)
        bridge.notePasteTrigger(.drawerChip)

        let report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.gameControllerKeyEvents, 4)
        XCTAssertTrue(report.gameControllerCommandSeen)
        XCTAssertTrue(report.gameControllerCommandWithV)
        XCTAssertEqual(report.uiKitKeyEvents, 1)
        XCTAssertFalse(report.uiKitCommandSeen)
        XCTAssertEqual(report.pasteFromSystemPasteAction, 1)
        XCTAssertEqual(report.pasteFromDrawerChip, 1)
        XCTAssertEqual(bridge.drainKeyboardDiagnostics(), SessionKeyboardDiagnostics(), "drained")
    }

    func testTextEditingFollowsATextFieldWithTheKeyboard() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try XCTUnwrap(scene.windows.first(where: \.isKeyWindow))
        let field = UITextField()
        window.addSubview(field)
        defer { field.removeFromSuperview() }
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertTrue(NativeStreamTextEditing.isActive)
        XCTAssertTrue(field.resignFirstResponder())
        XCTAssertFalse(NativeStreamTextEditing.isActive)

        let surface = NativeStreamTouchView()
        window.addSubview(surface)
        defer { surface.removeFromSuperview() }
        XCTAssertTrue(surface.isFirstResponder)
        XCTAssertFalse(NativeStreamTextEditing.isActive, "the stream surface is not a text field")
    }

    // MARK: Helpers

    private func makeBridge(
        pasteEnabled: Bool,
        focused: Bool,
        textFieldEditing: Bool = false
    ) -> (NativeStreamInputBridge, KeyEventSink, ManualDelay) {
        // Text is typed only when a test ticks it along, and a waiting key goes only when a
        // test lets it.
        let delay = ManualDelay()
        let bridge = NativeStreamInputBridge(textTicker: { _, _ in {} }, pasteKeyDelay: delay.delay)
        let sink = KeyEventSink()
        bridge.sink = sink
        bridge.keyboardPasteEnabled = pasteEnabled
        bridge.streamSurfaceFocused = focused
        bridge.textFieldEditing = { textFieldEditing }
        return (bridge, sink, delay)
    }

    private func pressCommandV(on bridge: NativeStreamInputBridge) {
        bridge.handleHardwareKey(.leftGUI, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: true, modifiers: 0x02)
        bridge.handleHardwareKey(.keyV, pressed: false, modifiers: 0x02)
        bridge.handleHardwareKey(.leftGUI, pressed: false, modifiers: 0x00)
    }
}

/// A one-shot delay that runs only when a test fires it.
private final class ManualDelay {
    private(set) var waits: [TimeInterval] = []
    private var action: (() -> Void)?
    var pending: Bool { action != nil }

    var delay: NativeStreamInputBridge.Delay {
        { [weak self] seconds, action in
            self?.waits.append(seconds)
            self?.action = action
            return { [weak self] in self?.action = nil }
        }
    }

    func fire() {
        let action = self.action
        self.action = nil
        action?()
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
