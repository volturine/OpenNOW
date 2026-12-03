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

/// When the Paste pill is offered. Each clipboard change is offered at most once: once the pill
/// has shown it, it is not offered again, however the pill went away. A new copy offers it again.
struct NativeStreamPasteOffer: Equatable {
    /// How long the pill stays without being touched.
    static let visibleDuration: TimeInterval = 6

    /// The clipboard change last offered or pasted.
    private(set) var handledChangeCount: Int?
    /// When the pill appeared or was last touched; `nil` while it is hidden.
    private(set) var visibleSince: TimeInterval?

    var isVisible: Bool { visibleSince != nil }

    init(handledChangeCount: Int? = nil) {
        self.handledChangeCount = handledChangeCount
    }

    /// Looks at the clipboard again. `allowed` is whether the pill may be over the game at all
    /// right now; while it is not, the pill hides and nothing is asked of the clipboard.
    /// `hasStrings` is asked only for a change not offered yet. Returns whether the pill appeared.
    mutating func evaluate(
        changeCount: () -> Int,
        hasStrings: () -> Bool,
        allowed: Bool,
        now: TimeInterval
    ) -> Bool {
        guard allowed else {
            visibleSince = nil
            return false
        }
        let current = changeCount()
        guard current != handledChangeCount, hasStrings() else { return false }
        handledChangeCount = current
        visibleSince = now
        return true
    }

    /// The player is touching the pill, so it stays its full time from now.
    mutating func noteInteraction(now: TimeInterval) {
        if visibleSince != nil { visibleSince = now }
    }

    /// Hides the pill once it has gone untouched for `visibleDuration`. Returns whether it hid.
    mutating func expire(now: TimeInterval) -> Bool {
        guard let visibleSince, now - visibleSince >= Self.visibleDuration else { return false }
        self.visibleSince = nil
        return true
    }

    /// Pasted from the pill, or dismissed.
    mutating func hide() {
        visibleSince = nil
    }

    /// The clipboard was pasted another way (the drawer's Paste), so this copy is done.
    mutating func notePasted(changeCount: Int) {
        handledChangeCount = changeCount
        visibleSince = nil
    }
}

/// Drives the Paste pill: when to look at the clipboard, the six-second timeout, and remembering
/// the last change offered across streams and launches.
///
/// iOS reports a copy made in OpenNOW itself and a return to the app, but not a copy made while
/// OpenNOW stays active: one in another app beside it in Split View or Stage Manager, or one that
/// arrives from a Mac through Universal Clipboard. So while the pill is allowed, the model also
/// looks at the clipboard's change count every `pollInterval`, and when the window becomes key
/// again. That count says only that something changed, never what, so iOS does not ask to allow a
/// paste for it.
final class NativeStreamPastePillModel: ObservableObject {
    /// Runs `action` after `delay` seconds until the returned closure cancels it.
    typealias Scheduler = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> () -> Void
    /// Calls `tick` every `interval` seconds until the returned closure cancels it.
    typealias Ticker = NativeStreamTextTypist.Ticker

    /// How often the clipboard's change count is looked at while the pill is allowed.
    static let pollInterval: TimeInterval = 1

    static let mainQueueScheduler: Scheduler = { delay, action in
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    static let handledChangeCountKey = "OpenNOW.iOS.streamPastePillHandledChangeCount"

    @Published private(set) var isVisible = false

    /// Called each time the pill appears, for the session report.
    var onShown: (() -> Void)?

    private var offer: NativeStreamPasteOffer
    private let pasteboard: NativeStreamPasteboardProbe
    private let defaults: UserDefaults?
    private let now: () -> TimeInterval
    private let schedule: Scheduler
    private let poll: Ticker
    private let autoHides: () -> Bool
    private var allowed = false
    private var cancelExpiry: (() -> Void)?
    private var stopPolling: (() -> Void)?
    private let notificationCenter: NotificationCenter?
    private var observers: [NSObjectProtocol] = []

    /// `autoHides` is false while VoiceOver runs: six seconds is not long enough to find the pill
    /// by swiping, so it stays until pasted or dismissed.
    init(
        pasteboard: NativeStreamPasteboardProbe,
        defaults: UserDefaults? = .standard,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        schedule: @escaping Scheduler = NativeStreamPastePillModel.mainQueueScheduler,
        poll: @escaping Ticker = NativeStreamTextTypist.mainRunLoopTicker,
        autoHides: @escaping () -> Bool = { true },
        notificationCenter: NotificationCenter? = nil
    ) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.now = now
        self.schedule = schedule
        self.poll = poll
        self.autoHides = autoHides
        self.notificationCenter = notificationCenter
        offer = NativeStreamPasteOffer(handledChangeCount: defaults?.object(forKey: Self.handledChangeCountKey) as? Int)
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
        self.init(pasteboard: UIPasteboard.general, autoHides: { !UIAccessibility.isVoiceOverRunning },
                  notificationCenter: .default)
    }
    #endif

    deinit {
        cancelExpiry?()
        stopPolling?()
        observers.forEach { notificationCenter?.removeObserver($0) }
    }

    /// Whether the pill may be over the game: streaming, the setting on, nothing open on top.
    /// Becoming allowed looks at the clipboard, which is how a stream's start offers a copy, and
    /// starts looking again every `pollInterval`; no longer allowed stops that.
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
        let shown = offer.evaluate(
            changeCount: { pasteboard.changeCount },
            hasStrings: { pasteboard.hasStrings },
            allowed: allowed,
            now: now()
        )
        if shown {
            onShown?()
            #if canImport(UIKit)
            UIAccessibility.post(notification: .announcement, argument: "Paste into game available")
            #endif
        }
        sync()
    }

    /// A drag on the pill; it stays its full time from now.
    func noteInteraction() {
        offer.noteInteraction(now: now())
        sync()
    }

    func dismiss() {
        offer.hide()
        sync()
    }

    /// The pill's paste went to the game.
    func pasted() {
        offer.hide()
        sync()
    }

    /// The clipboard was pasted another way, so the pill does not offer this copy.
    func clipboardPasted() {
        offer.notePasted(changeCount: pasteboard.changeCount)
        sync()
    }

    private func expireIfDue() {
        _ = offer.expire(now: now())
        sync()
    }

    private func sync() {
        if let handled = offer.handledChangeCount,
           defaults?.object(forKey: Self.handledChangeCountKey) as? Int != handled {
            defaults?.set(handled, forKey: Self.handledChangeCountKey)
        }
        cancelExpiry?()
        cancelExpiry = nil
        if let since = offer.visibleSince, autoHides() {
            let remaining = max(0, since + NativeStreamPasteOffer.visibleDuration - now())
            cancelExpiry = schedule(remaining) { [weak self] in self?.expireIfDue() }
        }
        if isVisible != offer.isVisible { isVisible = offer.isVisible }
    }
}

#if canImport(UIKit)
/// Where the Paste pill sits: centred under the stream's top row, so it covers neither the stats
/// HUD nor the stream controls button, and inside the window's safe area.
struct NativeStreamPastePillSlot: View {
    @ObservedObject var model: NativeStreamPastePillModel
    /// The window's real safe area (`NativeStreamSafeAreaReader`).
    let safeArea: EdgeInsets
    /// How far down the screen the content above the slot reaches at least.
    let contentAbove: CGFloat
    /// How far down the screen the pill's top edge has to be, such as below the on-screen
    /// controller's top row.
    var minimumTop: CGFloat = 0
    let onPaste: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.isVisible {
                NativeStreamPastePill(model: model, onPaste: onPaste)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, model.isVisible ? max(8, max(safeArea.top + 8, minimumTop) - contentAbove) : 0)
        .padding(.leading, max(16, safeArea.leading + 8))
        .padding(.trailing, max(16, safeArea.trailing + 8))
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.22), value: model.isVisible)
    }
}

/// The Paste pill over the game: the system paste control, which pastes without iOS asking to
/// allow it, and a close button. A swipe up or sideways dismisses it too.
struct NativeStreamPastePill: View {
    @ObservedObject var model: NativeStreamPastePillModel
    let onPaste: (String) -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var controlHeight: CGFloat = OpenNOWSpacing.hitTarget
    @State private var drag: CGSize = .zero

    var body: some View {
        let height = min(max(controlHeight, OpenNOWSpacing.hitTarget), 72)
        HStack(spacing: 2) {
            NativeStreamPasteControl(
                foreground: UIColor(theme.focusText),
                background: UIColor(theme.focus),
                onPaste: { text in
                    model.pasted()
                    if let text { onPaste(text) }
                }
            )
            .frame(minWidth: 88)
            .frame(height: height)

            Button {
                model.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: height, height: height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss paste")
        }
        .padding(2)
        .openNowGlass(radius: height / 2 + 2, strong: true)
        // The system draws the paste control and names it "Paste" itself, out of the app's
        // reach; the group around it says where it pastes, as VoiceOver moves into it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Paste into game")
        .offset(reduceMotion ? .zero : drag)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    model.noteInteraction()
                    drag = CGSize(width: value.translation.width, height: min(0, value.translation.height))
                }
                .onEnded { value in
                    let swiped = value.translation.height < -24 || abs(value.translation.width) > 60
                    if swiped { model.dismiss() }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { drag = .zero }
                }
        )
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

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TargetView, context: Context) -> CGSize? {
        let fitting = uiView.fittingSize
        return CGSize(width: fitting.width, height: proposal.height ?? fitting.height)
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

        var fittingSize: CGSize { control?.intrinsicContentSize ?? .zero }

        /// A control's configuration is fixed once it is made, so new colours make a new one.
        func configure(foreground: UIColor, background: UIColor) {
            if let colors, colors.foreground == foreground, colors.background == background { return }
            colors = (foreground, background)
            let configuration = UIPasteControl.Configuration()
            configuration.displayMode = .iconAndLabel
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
