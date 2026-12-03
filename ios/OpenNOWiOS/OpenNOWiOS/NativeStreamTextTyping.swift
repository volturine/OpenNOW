import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// Types text into the game one Unicode scalar at a time, a frame apart.
///
/// The host types only the first character of a Unicode text packet (seen on an iPad: a pasted
/// line arrived as its first letter, and a single character always arrives), so every scalar
/// goes in a packet of its own. Back to back, several of those can land in one game frame, and a
/// game that reads typed text once a frame keeps only one of them; one 60 Hz frame apart, each
/// gets a frame to itself.
final class NativeStreamTextTypist {
    /// One frame at 60 fps (16.7 ms), the rate games commonly run their input and UI at. Slower
    /// only makes a paste take longer: the 2,000-character cap types in about 33 seconds.
    static let interval: TimeInterval = 1.0 / 60

    /// Calls `tick` every `interval` seconds until the returned closure cancels it.
    typealias Ticker = (_ interval: TimeInterval, _ tick: @escaping () -> Void) -> () -> Void

    /// A repeating timer on the main run loop, in the common modes, so typing goes on while a
    /// control is being dragged or scrolled.
    static let mainRunLoopTicker: Ticker = { interval, tick in
        let timer = Timer(timeInterval: interval, repeats: true) { _ in tick() }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }

    private struct Item {
        let packet: Data
        /// The last scalar of a character, so the character has been typed once it is sent.
        let endsCharacter: Bool
        let paste: Bool
    }

    private let ticker: Ticker
    private let send: (Data) -> Void
    private var queue: [Item] = []
    private var next = 0
    private var stopTicker: (() -> Void)?

    /// Called once each character has been sent whole, with whether it came from a paste.
    var onCharacterSent: ((_ paste: Bool) -> Void)?

    init(ticker: @escaping Ticker = NativeStreamTextTypist.mainRunLoopTicker, send: @escaping (Data) -> Void) {
        self.ticker = ticker
        self.send = send
    }

    deinit { stopTicker?() }

    /// Packets still to be sent.
    var pendingPacketCount: Int { queue.count - next }

    /// Queues the text behind anything still being typed. A paste that replaces pending text
    /// takes the place of any paste still being typed, but not of stream-keyboard text, which
    /// the keyboard has already taken out of its field.
    /// The first scalar goes at once when nothing is being typed; the rest follow a frame apart.
    /// Text that replaces other text keeps its pace, so no two packets go within one frame.
    func type(_ batch: NativeStreamUnicodeInputBatch, paste: Bool, replacingPending: Bool) {
        if replacingPending {
            queue = queue[next...].filter { !$0.paste }
            next = 0
        }
        for character in batch.characters {
            for (index, packet) in character.enumerated() {
                queue.append(Item(packet: packet, endsCharacter: index == character.count - 1, paste: paste))
            }
        }
        guard stopTicker == nil, pendingPacketCount > 0 else { return }
        sendNext()
        guard pendingPacketCount > 0 else { return }
        stopTicker = ticker(Self.interval) { [weak self] in self?.sendNext() }
    }

    /// Drops whatever has not been sent yet.
    func cancel() {
        stopTicker?()
        stopTicker = nil
        queue.removeAll()
        next = 0
    }

    private func sendNext() {
        guard next < queue.count else {
            cancel()
            return
        }
        let item = queue[next]
        next += 1
        send(item.packet)
        if item.endsCharacter { onCharacterSent?(item.paste) }
        if next == queue.count { cancel() }
    }
}

#if canImport(UIKit)
/// Whether a text field or text view has the keyboard, so Cmd+V is its own paste and not the
/// game's.
enum NativeStreamTextEditing {
    static var isActive: Bool { UIResponder.nativeStreamFirstResponder() is UIKeyInput }
}

extension UIResponder {
    private static weak var nativeStreamFoundFirstResponder: UIResponder?

    /// The first responder, found by sending an action to no target, which UIKit hands to it.
    static func nativeStreamFirstResponder() -> UIResponder? {
        nativeStreamFoundFirstResponder = nil
        UIApplication.shared.sendAction(#selector(nativeStreamNoteFirstResponder(_:)), to: nil, from: nil, for: nil)
        return nativeStreamFoundFirstResponder
    }

    @objc private func nativeStreamNoteFirstResponder(_ sender: Any?) {
        UIResponder.nativeStreamFoundFirstResponder = self
    }
}
#endif
