import Foundation

/// The modifier flags a key packet carries, as the Mac desktop app sends them.
///
/// Command plays the part Ctrl plays on Windows, so Cmd+C, Cmd+V, Cmd+A or Cmd+Z reach the game
/// as Ctrl+C, Ctrl+V, Ctrl+A or Ctrl+Z, and Control takes the Windows key's place. The key
/// tables send the keys themselves the same way: Command as Left/Right Ctrl, Control as
/// Left/Right Windows.
enum NativeStreamKeyboardModifiers {
    static let shift: UInt16 = 0x01
    static let ctrl: UInt16 = 0x02
    static let alt: UInt16 = 0x04
    static let windows: UInt16 = 0x08
    static let capsLock: UInt16 = 0x10
    static let numLock: UInt16 = 0x20

    static func flags(
        shift: Bool,
        control: Bool,
        option: Bool,
        command: Bool,
        capsLock: Bool,
        numLock: Bool
    ) -> UInt16 {
        var value: UInt16 = 0
        if shift { value |= Self.shift }
        if command { value |= Self.ctrl }
        if option { value |= Self.alt }
        if control { value |= Self.windows }
        if capsLock { value |= Self.capsLock }
        if numLock { value |= Self.numLock }
        return value
    }
}

/// Cmd+V on a hardware keyboard, which pastes the device clipboard into the game while
/// "Paste Into Games" is on, instead of reaching the host as Ctrl+V.
enum NativeStreamPasteShortcut {
    static let virtualKeyV: UInt16 = 0x56

    /// V with Command and no other held modifier. Command arrives as the Ctrl flag; Caps Lock
    /// and Num Lock do not count.
    static func matches(virtualKey: UInt16, modifiers: UInt16) -> Bool {
        let held = NativeStreamKeyboardModifiers.shift | NativeStreamKeyboardModifiers.ctrl
            | NativeStreamKeyboardModifiers.alt | NativeStreamKeyboardModifiers.windows
        return virtualKey == virtualKeyV && modifiers & held == NativeStreamKeyboardModifiers.ctrl
    }
}

/// What one keyboard path (GameController or UIKit) lets through around a paste: the V of a
/// Cmd+V that pastes never reaches the host, neither its press nor its release.
struct NativeStreamPasteKeyFilter {
    private(set) var holdingPasteKey = false

    /// Whether this key event goes to the host. `pasting` is whether Cmd+V pastes right now.
    mutating func forwards(virtualKey: UInt16, modifiers: UInt16, pressed: Bool, pasting: Bool) -> Bool {
        guard virtualKey == NativeStreamPasteShortcut.virtualKeyV else { return true }
        if pressed {
            guard pasting, NativeStreamPasteShortcut.matches(virtualKey: virtualKey, modifiers: modifiers) else {
                return true
            }
            holdingPasteKey = true
            return false
        }
        guard holdingPasteKey else { return true }
        holdingPasteKey = false
        return false
    }
}

/// The modifier keys the host believes are held, so a paste can let go of them first and the
/// game does not read the typed text as Ctrl shortcuts — what the desktop app does before it
/// types a paste. A modifier released that way stays released: its physical release is not
/// sent again, until the key is pressed afresh.
struct NativeStreamHostModifierState {
    private(set) var held: Set<UInt16> = []
    private var releasedForPaste: Set<UInt16> = []

    /// Shift, Ctrl and Alt on either side, and both Windows keys.
    static func isModifier(_ virtualKey: UInt16) -> Bool {
        (0xa0...0xa5).contains(virtualKey) || virtualKey == 0x5b || virtualKey == 0x5c
    }

    /// Whether this key event goes to the host; notes what the host then holds.
    mutating func forwards(virtualKey: UInt16, pressed: Bool) -> Bool {
        guard Self.isModifier(virtualKey) else { return true }
        if pressed {
            releasedForPaste.remove(virtualKey)
            held.insert(virtualKey)
            return true
        }
        guard !releasedForPaste.contains(virtualKey) else { return false }
        held.remove(virtualKey)
        return true
    }

    /// The modifiers to release on the host before a paste, in a stable order.
    mutating func releaseForPaste() -> [UInt16] {
        let keys = held.sorted()
        releasedForPaste.formUnion(held)
        held.removeAll()
        return keys
    }
}

/// One paste per Cmd+V press. UIKit's paste command can run again while V is held, and the
/// stream surface pastes itself if the system command did not run for the press.
struct NativeStreamKeyboardPasteGate {
    private var pressActive = false
    private var pastedThisPress = false

    mutating func pressBegan() {
        pressActive = true
        pastedThisPress = false
    }

    /// Whether a paste command should paste now. A paste outside a Cmd+V press, such as Edit >
    /// Paste in the iPad menu bar, always does.
    mutating func shouldPaste() -> Bool {
        guard pressActive else { return true }
        guard !pastedThisPress else { return false }
        pastedThisPress = true
        return true
    }

    mutating func pressEnded() {
        pressActive = false
        pastedThisPress = false
    }
}
