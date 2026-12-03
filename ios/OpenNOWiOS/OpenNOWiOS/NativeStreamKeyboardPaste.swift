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
    /// This path sent a V press to the host. Only then does a V release go: one whose press
    /// was held back, or never came this way, would reach the host unpaired.
    private var forwardedPress = false

    /// Whether this key event goes to the host. `pasting` is whether Cmd+V pastes right now.
    /// `pastePressActive` is whether a Cmd+V press is pasting as another path saw it, such as
    /// the stream's key command: its V is held back even where this path did not see Command.
    mutating func forwards(
        virtualKey: UInt16,
        modifiers: UInt16,
        pressed: Bool,
        pasting: Bool,
        pastePressActive: Bool = false
    ) -> Bool {
        guard virtualKey == NativeStreamPasteShortcut.virtualKeyV else { return true }
        guard pressed else {
            defer {
                forwardedPress = false
                holdingPasteKey = false
            }
            return forwardedPress
        }
        if pastePressActive
            || (pasting && NativeStreamPasteShortcut.matches(virtualKey: virtualKey, modifiers: modifiers)) {
            holdingPasteKey = true
            return false
        }
        forwardedPress = true
        return true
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

/// One paste per Cmd+V press, shared by every path that can paste for it: the system Paste
/// command on the stream surface, the stream's own Cmd+V key command, and the surface's
/// fallback. UIKit's paste and key commands can run again while V is held.
struct NativeStreamKeyboardPasteGate {
    /// A press whose V release no path reported is over once nothing has repeated it for this
    /// long, so a lost release cannot stop later presses from pasting. Held keys repeat well
    /// inside it at the system's default key-repeat settings.
    static let pressTimeout: TimeInterval = 1

    private var pressActive = false
    private var pastedThisPress = false
    private var lastSeenAt: TimeInterval = -.infinity

    /// Notes a Cmd+V press as a path sees it. Returns whether it is a new press rather than the
    /// same one seen again, by another path or as a key repeat.
    @discardableResult
    mutating func pressBegan(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        defer { lastSeenAt = now }
        if isPressActive(now: now) { return false }
        pressActive = true
        pastedThisPress = false
        return true
    }

    /// Whether a Cmd+V press is under way, so its V stays away from the game.
    func isPressActive(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        pressActive && now - lastSeenAt < Self.pressTimeout
    }

    /// Whether a paste command should paste now. A paste outside a Cmd+V press, such as Edit >
    /// Paste in the iPad menu bar, always does.
    mutating func shouldPaste(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard isPressActive(now: now) else { return true }
        guard !pastedThisPress else { return false }
        pastedThisPress = true
        return true
    }

    /// A paste for the press has finished. Reading the clipboard can wait on iOS asking to
    /// allow the paste, with the press's other key events queued behind it, so the press
    /// times out from now rather than from when it began.
    mutating func pasteFinished(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if pressActive { lastSeenAt = now }
    }

    mutating func pressEnded() {
        pressActive = false
        pastedThisPress = false
    }
}

/// What started a paste into the game, for the session report.
enum NativeStreamPasteSource {
    /// The system Paste command reaching the stream surface (Cmd+V, or Edit > Paste).
    case systemPasteAction
    /// The stream's own Cmd+V key command.
    case keyCommand
    /// The stream surface pasting itself because no command ran for a Cmd+V press.
    case fallback
    /// Paste under Send to game in the stream drawer.
    case drawerChip
    /// The Paste pill over the game, offered after a copy.
    case pastePill
}
