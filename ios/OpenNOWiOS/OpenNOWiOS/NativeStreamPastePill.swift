import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// What the Paste pill may learn about the device clipboard: that it changed, and that it holds
/// text. Neither reads what was copied, so neither makes iOS ask to allow a paste. The text
/// itself only ever comes through the system paste control, when the player taps it.
protocol NativeStreamPasteboardProbe: AnyObject {
    var changeCount: Int { get }
    var hasStrings: Bool { get }
}

#if canImport(UIKit)
extension UIPasteboard: NativeStreamPasteboardProbe {}
#endif

/// Whether the clipboard holds text not pasted into a game yet, which is what lights the Paste
/// pill up. A copy stays new until it is pasted; a copy without text is not new.
struct NativeStreamPasteOffer: Equatable {
    /// The clipboard change last pasted into a game.
    private(set) var pastedChangeCount: Int?
    /// The change last looked at, so `hasStrings` is asked once per change.
    private var examinedChangeCount: Int?
    private(set) var hasNewCopy = false

    init(pastedChangeCount: Int? = nil) {
        self.pastedChangeCount = pastedChangeCount
    }

    /// Looks at the clipboard again. While `allowed` is false nothing is asked of the clipboard
    /// and nothing changes. `hasStrings` is asked only for a change not looked at yet. Returns
    /// whether this found a new copy.
    mutating func evaluate(changeCount: () -> Int, hasStrings: () -> Bool, allowed: Bool) -> Bool {
        guard allowed else { return false }
        let current = changeCount()
        guard current != examinedChangeCount else { return false }
        examinedChangeCount = current
        hasNewCopy = current != pastedChangeCount && hasStrings()
        return hasNewCopy
    }

    /// The clipboard, at this change, went to the game.
    mutating func notePasted(changeCount: Int) {
        pastedChangeCount = changeCount
        examinedChangeCount = changeCount
        hasNewCopy = false
    }
}

/// Drives the Paste pill's "new copy" look: when to look at the clipboard, and remembering the
/// last change pasted across streams and launches.
///
/// iOS reports a copy made in OpenNOW itself and a return to the app, but not a copy made while
/// OpenNOW stays active: one in another app beside it in Split View or Stage Manager, or one that
/// arrives from a Mac through Universal Clipboard. So while the pill is on screen, the model also
/// looks at the clipboard's change count every `pollInterval`, and when the window becomes key
/// again. That count says only that something changed, never what, so iOS does not ask to allow a
/// paste for it.
final class NativeStreamPastePillModel: ObservableObject {
    /// Calls `tick` every `interval` seconds until the returned closure cancels it.
    typealias Ticker = NativeStreamTextTypist.Ticker

    /// How often the clipboard's change count is looked at while the pill is on screen.
    static let pollInterval: TimeInterval = 1

    static let pastedChangeCountKey = "OpenNOW.iOS.streamPastePillHandledChangeCount"

    /// Whether the clipboard holds text not pasted into a game yet.
    @Published private(set) var hasNewCopy = false

    /// Called each time a new copy is found, for the session report.
    var onNewCopy: (() -> Void)?

    private var offer: NativeStreamPasteOffer
    private let pasteboard: NativeStreamPasteboardProbe
    private let defaults: UserDefaults?
    private let poll: Ticker
    private var allowed = false
    private var stopPolling: (() -> Void)?
    private let notificationCenter: NotificationCenter?
    private var observers: [NSObjectProtocol] = []

    init(
        pasteboard: NativeStreamPasteboardProbe,
        defaults: UserDefaults? = .standard,
        poll: @escaping Ticker = NativeStreamTextTypist.mainRunLoopTicker,
        notificationCenter: NotificationCenter? = nil
    ) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.poll = poll
        self.notificationCenter = notificationCenter
        offer = NativeStreamPasteOffer(pastedChangeCount: defaults?.object(forKey: Self.pastedChangeCountKey) as? Int)
        #if canImport(UIKit)
        if let notificationCenter {
            // A copy made in OpenNOW, a return after copying somewhere else, and the stream's
            // window taking the keyboard back from an app beside it.
            for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification,
                         UIWindow.didBecomeKeyNotification] {
                observers.append(notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refresh()
                })
            }
        }
        #endif
    }

    #if canImport(UIKit)
    /// The device clipboard, watched for copies and returns to the app.
    convenience init() {
        self.init(pasteboard: UIPasteboard.general, notificationCenter: .default)
    }
    #endif

    deinit {
        stopPolling?()
        observers.forEach { notificationCenter?.removeObserver($0) }
    }

    /// Whether the pill is on screen over a running stream. Becoming allowed looks at the
    /// clipboard and starts looking again every `pollInterval`; no longer allowed stops that.
    func setAllowed(_ allowed: Bool) {
        self.allowed = allowed
        if !allowed {
            stopPolling?()
            stopPolling = nil
        } else if stopPolling == nil {
            stopPolling = poll(Self.pollInterval) { [weak self] in self?.refresh() }
        }
        refresh()
    }

    /// Looks at the clipboard's change count, and only for a new change whether it holds text.
    func refresh() {
        let found = offer.evaluate(
            changeCount: { pasteboard.changeCount },
            hasStrings: { pasteboard.hasStrings },
            allowed: allowed
        )
        if found {
            onNewCopy?()
            #if canImport(UIKit)
            UIAccessibility.post(notification: .announcement, argument: "New copy ready to paste into game")
            #endif
        }
        sync()
    }

    /// The pill's paste went to the game.
    func pasted() {
        offer.notePasted(changeCount: pasteboard.changeCount)
        defaults?.set(offer.pastedChangeCount, forKey: Self.pastedChangeCountKey)
        sync()
    }

    private func sync() {
        if hasNewCopy != offer.hasNewCopy { hasNewCopy = offer.hasNewCopy }
    }
}

#if canImport(UIKit)
/// The Paste pill in the stream's top row, beside the stream controls button: the system paste
/// control, which pastes without iOS asking to allow it. It is filled with the accent colour
/// while the clipboard holds text not pasted yet, and dark like its neighbour otherwise.
struct NativeStreamPastePill: View {
    @ObservedObject var model: NativeStreamPastePillModel
    let onPaste: (String) -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The top row's button size.
    static let side: CGFloat = 42

    var body: some View {
        NativeStreamPasteControl(
            foreground: model.hasNewCopy ? UIColor(theme.focusText) : .white,
            // Opaque: the system refuses a paste from a control it cannot see clearly.
            background: model.hasNewCopy ? UIColor(theme.focus) : UIColor(white: 0.13, alpha: 1),
            onPaste: { text in
                model.pasted()
                if let text { onPaste(text) }
            }
        )
        .frame(width: Self.side, height: Self.side)
        .overlay(Circle().stroke(Color.white.opacity(model.hasNewCopy ? 0.4 : 0.12), lineWidth: 1)
            .allowsHitTesting(false))
        .scaleEffect(model.hasNewCopy && !reduceMotion ? 1.08 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.6), value: model.hasNewCopy)
        // The system draws the paste control and names it "Paste" itself, out of the app's
        // reach; the group around it says where it pastes, as VoiceOver moves into it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Paste into game")
        .accessibilityValue(model.hasNewCopy ? "New copy" : "")
        .accessibilityIdentifier("stream-paste-pill")
        // Fixed dark, as the rest of the in-stream overlay: it sits on live video.
        .environment(\.colorScheme, .dark)
    }
}

/// `UIPasteControl` around a responder that accepts plain text and hands it on.
private struct NativeStreamPasteControl: UIViewRepresentable {
    let foreground: UIColor
    let background: UIColor
    let onPaste: (String?) -> Void

    func makeUIView(context: Context) -> TargetView {
        TargetView()
    }

    func updateUIView(_ view: TargetView, context: Context) {
        view.onPaste = onPaste
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        view.configure(foreground: foreground.resolvedColor(with: dark), background: background.resolvedColor(with: dark))
    }

    /// The paste control's target: it takes what the control pastes. The control holds its
    /// target weakly, so this view, which owns the control, is the target.
    final class TargetView: UIView {
        private(set) var control: UIPasteControl?
        var onPaste: (String?) -> Void = { _ in }
        private var colors: (foreground: UIColor, background: UIColor)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        /// A control's configuration is fixed once it is made, so new colours make a new one.
        func configure(foreground: UIColor, background: UIColor) {
            if let colors, colors.foreground == foreground, colors.background == background { return }
            colors = (foreground, background)
            let configuration = UIPasteControl.Configuration()
            configuration.displayMode = .iconOnly
            configuration.cornerStyle = .capsule
            configuration.baseForegroundColor = foreground
            configuration.baseBackgroundColor = background
            let next = UIPasteControl(configuration: configuration)
            next.target = self
            next.translatesAutoresizingMaskIntoConstraints = false
            control?.removeFromSuperview()
            addSubview(next)
            NSLayoutConstraint.activate([
                next.leadingAnchor.constraint(equalTo: leadingAnchor),
                next.trailingAnchor.constraint(equalTo: trailingAnchor),
                next.topAnchor.constraint(equalTo: topAnchor),
                next.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            control = next
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
                onPaste(nil)
                return
            }
            _ = provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                let text = (object as? NSString).map(String.init)
                DispatchQueue.main.async { self?.onPaste(text) }
            }
        }
    }
}
#endif
