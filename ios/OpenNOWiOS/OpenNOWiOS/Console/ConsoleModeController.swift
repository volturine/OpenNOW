import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Decides whether the app wants the console shell (§5.2), with desktop's rules (`Main.qml`
/// `consolePreferred`, `notePointerInput`, `noteControllerInput`, `applyConsoleSurface`):
///
/// - **Start in console mode** asks for it once, at launch. After launch, the setting and the
///   explicit choice are one value, as desktop's `ShellStore.requestConsoleSurface` makes them:
///   choosing a mode saves it as Start in console mode, and changing the setting switches the
///   shell at once (`SettingsState.qml` `requestConsoleSurface`, `setSetting`).
/// - **Enter console mode when a controller is the only input** enters on real button or stick
///   activity, never on a connection, never during a stream, and not within 30 seconds of a touch.
/// - **Leave console mode on touch** hands the screen back to touch on the next touch, unless
///   console mode was chosen explicitly (the pill or the sidebar), as desktop keeps an explicit
///   choice through pointer input.
/// - An explicit choice of touch mode (the pill's Touch mode, B on Home) holds until the person
///   chooses console mode again or turns automatic switching back on.
///
/// Whether the console shell is actually *shown* also needs an eligible screen
/// (`isEligible(idiom:verticalSizeClass:)`) and no stream on screen; that is the shell's call.
@MainActor
final class ConsoleModeController: ObservableObject {
    /// The automatic-switching settings this controller follows.
    struct Options: Equatable {
        var launchInConsoleMode = false
        var switchToConsoleOnPad = false
        var leaveConsoleOnTouch = true

        init(launchInConsoleMode: Bool = false, switchToConsoleOnPad: Bool = false, leaveConsoleOnTouch: Bool = true) {
            self.launchInConsoleMode = launchInConsoleMode
            self.switchToConsoleOnPad = switchToConsoleOnPad
            self.leaveConsoleOnTouch = leaveConsoleOnTouch
        }

        init(_ settings: AppSettings) {
            self.init(launchInConsoleMode: settings.launchInConsoleMode,
                      switchToConsoleOnPad: settings.switchToConsoleOnPad,
                      leaveConsoleOnTouch: settings.leaveConsoleOnTouch)
        }
    }

    /// The app's controller. `MainTabView` can be rebuilt by sign-in and bootstrap updates; the
    /// mode, and whether launch has been considered, outlive it.
    static let shared = ConsoleModeController()

    /// A touch this recent blocks automatic entry (desktop's pointer grace, `Main.qml` 30000 ms).
    static let touchGrace: TimeInterval = 30

    /// Whether the console shell is wanted. Shown only on an eligible screen outside a stream.
    @Published private(set) var prefersConsole = false

    private(set) var options = Options()
    private(set) var isStreaming = false
    private(set) var lastTouch: Date?

    private var startupConsidered = false
    private var startupRequested = false
    /// Console mode chosen explicitly; touch does not leave it.
    private var forceConsole = false
    /// Touch mode chosen explicitly; controller input does not enter.
    private var touchExplicitlySelected = false
    /// A touch has taken the screen back (with Leave console mode on touch).
    private var touchSelectedByTouch = false
    /// Controller activity asked for console mode (with automatic switching on).
    private var heldByController = false

    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Console mode applies to iPad, and to iPhone in landscape (§5.2). An iPhone in portrait
    /// keeps the touch shell and picks console mode up again on rotation; the app never forces a
    /// rotation outside a stream.
    nonisolated static func isEligible(idiom: UIUserInterfaceIdiom, verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        switch idiom {
        case .pad: return true
        case .phone: return verticalSizeClass == .compact
        default: return false
        }
    }

    /// Whether a touch happened within the last 30 seconds.
    var touchRecentlyActive: Bool {
        guard let lastTouch else { return false }
        return now().timeIntervalSince(lastTouch) < Self.touchGrace
    }

    // MARK: Settings and launch

    /// Reads Start in console mode once per launch; later calls only follow the options.
    func considerStartup(_ options: Options) {
        update(options)
        guard !startupConsidered else { return }
        startupConsidered = true
        startupRequested = options.launchInConsoleMode && !touchSelectedByTouch && !touchExplicitlySelected
        recompute()
    }

    /// Follows the settings. Turning automatic switching on overrides an earlier explicit choice
    /// of touch mode, as a deliberate opt-in does on desktop; either change forgets the
    /// controller's earlier request. After launch, a change to Start in console mode is an
    /// explicit choice of that mode, as desktop's Settings toggle is.
    func update(_ newOptions: Options) {
        let old = options
        options = newOptions
        if old.switchToConsoleOnPad != newOptions.switchToConsoleOnPad {
            heldByController = false
            if newOptions.switchToConsoleOnPad { touchExplicitlySelected = false }
        }
        if startupConsidered, old.launchInConsoleMode != newOptions.launchInConsoleMode {
            choose(console: newOptions.launchInConsoleMode)
            return
        }
        recompute()
    }

    /// While a stream is up, controller input never changes the mode.
    func setStreaming(_ streaming: Bool) {
        isStreaming = streaming
    }

    // MARK: Input

    /// An explicit choice: the pill's Console mode or Touch mode item, the sidebar switch, B on
    /// Home, or Start in console mode changed in Settings. It clears the touch grace and any
    /// automatic request.
    func choose(console: Bool) {
        startupRequested = false
        touchExplicitlySelected = !console
        touchSelectedByTouch = false
        lastTouch = nil
        forceConsole = console
        if !console { heldByController = false }
        recompute()
    }

    /// An explicit choice from the shell, saved as Start in console mode for the next launch, as
    /// desktop's `requestConsoleSurface` saves `launchInConsoleMode`.
    func choose(console: Bool, saving settings: inout AppSettings) {
        choose(console: console)
        settings.launchInConsoleMode = console
        options.launchInConsoleMode = console
    }

    /// A finger (or pointer) touched the screen. It always starts the 30 second grace. With Leave
    /// console mode on touch, it also takes the screen back for touch when the console shell is
    /// showing, unless console mode was chosen explicitly. A touch while the console shell is not
    /// showing (an iPhone in portrait, a stream) leaves the mode alone.
    func noteTouch(consoleShown: Bool) {
        lastTouch = now()
        guard consoleShown, options.leaveConsoleOnTouch, !forceConsole else { return }
        touchSelectedByTouch = true
        heldByController = false
        startupRequested = false
        recompute()
    }

    /// Real button or stick activity from a controller (a connection is not activity). Enters
    /// console mode when automatic switching is on, outside a stream, without an explicit choice
    /// of touch mode and with no touch in the last 30 seconds. Returns whether it asked for
    /// console mode.
    @discardableResult
    func noteControllerInput() -> Bool {
        let allowed = !isStreaming && options.switchToConsoleOnPad && !touchExplicitlySelected && !touchRecentlyActive
        guard allowed else { return false }
        touchSelectedByTouch = false
        heldByController = true
        recompute()
        return true
    }

    private func recompute() {
        let touchHolds = options.leaveConsoleOnTouch && touchSelectedByTouch && !forceConsole
        let preferred = forceConsole || (!touchExplicitlySelected && !touchHolds
            && (startupRequested || (heldByController && options.switchToConsoleOnPad)))
        if preferred != prefersConsole { prefersConsole = preferred }
    }
}

// MARK: - Touch observation

#if canImport(UIKit)
/// Tells its owner about every touch that begins anywhere in its window, without taking part in
/// any gesture: the recogniser fails at once, cancels nothing and delays nothing.
struct ConsoleTouchObserver: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        view.onTouch = onTouch
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onTouch = onTouch
    }

    static func dismantleUIView(_ uiView: ObserverView, coordinator: ()) {
        uiView.detach()
    }

    final class ObserverView: UIView {
        var onTouch: () -> Void = {}
        private var recognizer: TouchRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let recognizer = TouchRecognizer { [weak self] in self?.onTouch() }
            window.addGestureRecognizer(recognizer)
            self.recognizer = recognizer
        }

        func detach() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }
    }

    private final class TouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private let handler: () -> Void

        init(handler: @escaping () -> Void) {
            self.handler = handler
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            handler()
            state = .failed
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
#endif
