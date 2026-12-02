import SwiftUI

/// The two places console focus can be: the page, or the nav pill along the bottom.
enum ConsoleFocusRegion: Hashable {
    case page
    case pill
}

/// Where a focusable was laid out, in the console shell's space.
struct ConsoleFocusFrame: Equatable {
    let id: String
    let region: ConsoleFocusRegion
    let rect: CGRect
}

struct ConsoleFocusAnchor {
    let id: String
    let region: ConsoleFocusRegion
    let anchor: Anchor<CGRect>
}

/// Every focusable's bounds, published by `.consoleFocusable` and resolved by the console shell.
struct ConsoleFocusAnchorKey: PreferenceKey {
    static var defaultValue: [ConsoleFocusAnchor] = []

    static func reduce(value: inout [ConsoleFocusAnchor], nextValue: () -> [ConsoleFocusAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

/// Console mode's focus engine (§5.3). The page's focusables form a spatial
/// `ControllerFocusGraph`, so the D-pad moves through a grid by rows and columns; the nav pill's
/// items form a row of their own. Down past the page's last row moves to the pill and parks the
/// page's item, which then draws the parked style; up from the pill takes the parked item back.
/// Each page remembers the item it last focused and returns to it.
///
/// Focusables register with `.consoleFocusable(id:region:onActivate:onContext:)`; the shell
/// resolves their anchors and calls `sync(_:page:pillHome:)`. Views draw their state from
/// `focus(of:)`.
@MainActor
final class ConsoleFocusNavigator: ObservableObject {
    @Published private(set) var region: ConsoleFocusRegion = .page
    /// The item A acts on, in the current region.
    @Published private(set) var focusedID: String?
    /// The page's item while the pill has focus.
    @Published private(set) var parkedID: String?

    private struct Actions {
        let token: UUID
        let activate: () -> Void
        let context: (() -> Void)?
    }

    private var pageGraph = ControllerFocusGraph<String>(navigation: .spatial)
    private var pillGraph = ControllerFocusGraph<String>(navigation: .readingOrder)
    private var known: [ConsoleFocusRegion: Set<String>] = [:]
    private var actions: [String: Actions] = [:]
    private var remembered: [String: String] = [:]
    private var page: String?
    private var pendingRestore: String?
    /// The pill item focus lands on from the page: the current page's.
    private var pillHome: String?

    /// How an item draws: focused, parked or idle.
    func focus(of id: String) -> OpenNOWConsoleFocus {
        if id == focusedID { return .focused }
        if id == parkedID { return .parked }
        return .idle
    }

    // MARK: Registration

    /// Records what A (and X or Menu) do for an item. Returns a token for `unregister`.
    @discardableResult
    func register(_ id: String, onActivate: @escaping () -> Void, onContext: (() -> Void)? = nil) -> UUID {
        let token = UUID()
        actions[id] = Actions(token: token, activate: onActivate, context: onContext)
        return token
    }

    /// Forgets an item's actions, unless a newer view has registered the same id since.
    func unregister(_ id: String, token: UUID) {
        if actions[id]?.token == token { actions[id] = nil }
    }

    /// Takes the frames the shell resolved for `page`. A new page starts its own graph and
    /// focuses the item it remembered, or its first; items that are gone are dropped.
    func sync(_ frames: [ConsoleFocusFrame], page newPage: String, pillHome: String?) {
        self.pillHome = pillHome
        if newPage != page { switchPage(to: newPage) }
        for region in [ConsoleFocusRegion.page, .pill] {
            let current = frames.filter { $0.region == region }
            let ids = Set(current.map(\.id))
            for gone in known[region, default: []].subtracting(ids) {
                mutateGraph(region) { $0.remove(gone) }
            }
            for frame in current {
                mutateGraph(region) {
                    $0.register(frame.id, enabled: true)
                    $0.setFrame(frame.rect, for: frame.id)
                }
            }
            known[region] = ids
        }
        settleFocus()
        publish()
    }

    // MARK: Input

    /// Moves focus one step. Down past the page's edge moves to the pill; up from the pill
    /// returns to the page's parked item.
    func move(_ direction: ConsoleDirection) {
        switch region {
        case .page:
            switch pageGraph.move(direction) {
            case .edge(.down), .empty:
                if direction == .down { enterPill() }
            default:
                break
            }
        case .pill:
            switch direction {
            case .up:
                if !pageGraph.reachable.isEmpty {
                    region = .page
                    _ = pageGraph.claimFocus()
                }
            case .left, .right:
                _ = pillGraph.move(direction)
            case .down:
                break
            }
        }
        publish()
    }

    /// A on the focused item.
    func activate() {
        guard let focusedID else { return }
        actions[focusedID]?.activate()
    }

    /// X or Menu on the focused item. Returns whether the item has a context action.
    @discardableResult
    func context() -> Bool {
        guard let focusedID, let context = actions[focusedID]?.context else { return false }
        context()
        return true
    }

    /// Focus returns to the page, as LB and RB leave it.
    func focusPage() {
        guard region != .page else { return }
        region = .page
        _ = pageGraph.claimFocus()
        publish()
    }

    // MARK: Private

    private func mutateGraph(_ region: ConsoleFocusRegion, _ body: (inout ControllerFocusGraph<String>) -> Void) {
        switch region {
        case .page: body(&pageGraph)
        case .pill: body(&pillGraph)
        }
    }

    private func switchPage(to newPage: String) {
        if let page, let last = pageGraph.focused ?? pageGraph.parked {
            remembered[page] = last
        }
        page = newPage
        pageGraph = ControllerFocusGraph(navigation: .spatial)
        known[.page] = []
        pendingRestore = remembered[newPage]
    }

    /// A page with nothing focused focuses its remembered item, or its first. While the pill has
    /// focus that item is parked instead.
    private func settleFocus() {
        guard pageGraph.focused == nil, pageGraph.parked == nil, !pageGraph.reachable.isEmpty else { return }
        if let restore = pendingRestore, pageGraph.focus(restore) {
            pendingRestore = nil
        } else {
            _ = pageGraph.claimFocus()
        }
        if region == .pill { pageGraph.park() }
    }

    private func enterPill() {
        guard !pillGraph.reachable.isEmpty else { return }
        pageGraph.park()
        region = .pill
        if let pillHome, pillGraph.focus(pillHome) { return }
        _ = pillGraph.claimFocus()
    }

    private func publish() {
        let focused = region == .page ? pageGraph.focused : pillGraph.focused
        if focusedID != focused { focusedID = focused }
        let parked = region == .pill ? pageGraph.parked : nil
        if parkedID != parked { parkedID = parked }
    }
}

// MARK: - Registration modifier

private struct ConsoleFocusNavigatorKey: EnvironmentKey {
    static let defaultValue: ConsoleFocusNavigator? = nil
}

extension EnvironmentValues {
    /// The console shell's focus navigator; nil outside the shell (the component gallery, tests).
    var consoleFocusNavigator: ConsoleFocusNavigator? {
        get { self[ConsoleFocusNavigatorKey.self] }
        set { self[ConsoleFocusNavigatorKey.self] = newValue }
    }
}

private struct ConsoleFocusable: ViewModifier {
    let id: String
    let region: ConsoleFocusRegion
    let onActivate: () -> Void
    let onContext: (() -> Void)?

    @Environment(\.consoleFocusNavigator) private var navigator
    @State private var token: UUID?

    func body(content: Content) -> some View {
        content
            .id(id)
            .anchorPreference(key: ConsoleFocusAnchorKey.self, value: .bounds) {
                [ConsoleFocusAnchor(id: id, region: region, anchor: $0)]
            }
            .onAppear {
                token = navigator?.register(id, onActivate: onActivate, onContext: onContext)
            }
            .onDisappear {
                if let token { navigator?.unregister(id, token: token) }
            }
    }
}

extension View {
    /// Makes this view a stop for console focus (§5.3): A calls `onActivate`, X or Menu calls
    /// `onContext`. The view's id is `id`, so a `ScrollViewReader` can bring it into view. Read
    /// the drawn state from `ConsoleFocusNavigator.focus(of:)`.
    func consoleFocusable(id: String, region: ConsoleFocusRegion = .page,
                          onActivate: @escaping () -> Void, onContext: (() -> Void)? = nil) -> some View {
        modifier(ConsoleFocusable(id: id, region: region, onActivate: onActivate, onContext: onContext))
    }

    /// Resolves the console focusables below this view and hands their frames to `navigator`.
    func consoleFocusFrames(_ navigator: ConsoleFocusNavigator, page: String, pillHome: String?) -> some View {
        overlayPreferenceValue(ConsoleFocusAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let frames = anchors.map { ConsoleFocusFrame(id: $0.id, region: $0.region, rect: proxy[$0.anchor]) }
                Color.clear
                    .onAppear { navigator.sync(frames, page: page, pillHome: pillHome) }
                    .onChangeCompat(of: frames) { navigator.sync($0, page: page, pillHome: pillHome) }
                    .onChangeCompat(of: page) { navigator.sync(frames, page: $0, pillHome: pillHome) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
