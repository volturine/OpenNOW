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
