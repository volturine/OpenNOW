import SwiftUI

/// The places console focus can be: the page, the nav pill along the bottom, or a side sheet
/// over both, which holds focus while it is open.
enum ConsoleFocusRegion: Hashable {
    case page
    case pill
    case sheet
}

/// Where a focusable was laid out, in the console shell's space. Spatial moves stay within an
/// item's `group` (console Settings' two panes).
struct ConsoleFocusFrame: Equatable {
    let id: String
    let region: ConsoleFocusRegion
    let rect: CGRect
    var group: String? = nil
}

struct ConsoleFocusAnchor {
    let id: String
    let region: ConsoleFocusRegion
    var group: String?
    let anchor: Anchor<CGRect>
}

/// What A, X (or Menu), Y and Left / Right do for a focusable. A reference, so a view can keep
/// its actions current as it redraws: a settings row's options change with the plan and the
/// aspect ratio, and the navigator calls whatever the row last drew.
final class ConsoleFocusActions {
    var activate: () -> Void
    var context: (() -> Void)?
    var secondary: (() -> Void)?
    /// Left (-1) or Right (+1) on an adjustable item (a settings value).
    var adjust: ((Int) -> Void)?

    init(activate: @escaping () -> Void, context: (() -> Void)? = nil, secondary: (() -> Void)? = nil,
         adjust: ((Int) -> Void)? = nil) {
        self.activate = activate
        self.context = context
        self.secondary = secondary
        self.adjust = adjust
    }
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
/// Each page remembers the item it last focused and returns to it. While a side sheet's items are
/// on screen, focus moves among them only and the page's item is parked; when they go, focus
/// returns to where it was.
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

    private struct Registration {
        let token: UUID
        let actions: ConsoleFocusActions
    }

    private var pageGraph = ControllerFocusGraph<String>(navigation: .spatial)
    private var pillGraph = ControllerFocusGraph<String>(navigation: .readingOrder)
    private var sheetGraph = ControllerFocusGraph<String>(navigation: .spatial)
    /// Where focus was when a sheet took it.
    private var regionBeforeSheet: ConsoleFocusRegion = .page
    /// The page item to focus once it is laid out (`requestFocus(_:)`).
    private var pendingFocus: String?
    /// The side sheet item to focus once it is laid out (`requestSheetFocus(_:)`).
    private var pendingSheetFocus: String?
    /// The group whose first item to focus once it is laid out (`requestGroupFocus(_:)`).
    private var pendingGroupFocus: String?
    /// Closes the open side sheet, for B.
    private var sheetDismiss: (token: UUID, dismiss: () -> Void)?
    /// The sheet has been told to close but its items are still on screen, sliding out. Focus has
    /// already left them, so A cannot choose an option of a sheet that is going.
    private var sheetClosing = false
    private var known: [ConsoleFocusRegion: Set<String>] = [:]
    private var actions: [String: Registration] = [:]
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

    /// Records what A, X (or Menu, where the page binds it), Y and Left / Right do for an item.
    /// Returns a token for `unregister`.
    @discardableResult
    func register(_ id: String, onActivate: @escaping () -> Void, onContext: (() -> Void)? = nil,
                  onSecondary: (() -> Void)? = nil, onAdjust: ((Int) -> Void)? = nil) -> UUID {
        register(id, actions: ConsoleFocusActions(activate: onActivate, context: onContext,
                                                   secondary: onSecondary, adjust: onAdjust))
    }

    /// Records an item's actions by reference, so its view can keep them current.
    @discardableResult
    func register(_ id: String, actions: ConsoleFocusActions) -> UUID {
        let token = UUID()
        self.actions[id] = Registration(token: token, actions: actions)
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
        for region in [ConsoleFocusRegion.page, .pill, .sheet] {
            let current = frames.filter { $0.region == region }
            let ids = Set(current.map(\.id))
            for gone in known[region, default: []].subtracting(ids) {
                mutateGraph(region) { $0.remove(gone) }
            }
            for frame in current {
                mutateGraph(region) {
                    $0.register(frame.id, enabled: true, group: frame.group)
                    $0.setFrame(frame.rect, for: frame.id)
                }
            }
            known[region] = ids
        }
        if sheetClosing, known[.sheet, default: []].isEmpty { sheetClosing = false }
        updateSheet()
        applyPendingFocus()
        applyPendingGroupFocus()
        applyPendingSheetFocus()
        settleFocus()
        publish()
    }

    /// Focuses a page item, now or as soon as it is laid out (a tile that moved, the tile that
    /// took a removed one's place). Under a sheet or the pill it is parked instead.
    func requestFocus(_ id: String) {
        pendingFocus = id
        applyPendingFocus()
        publish()
    }

    /// Focuses the first item of `group` in reading order as soon as one is laid out (console
    /// Settings' rows, which open focused as desktop's do). Under a sheet or the pill it is parked.
    func requestGroupFocus(_ group: String) {
        pendingGroupFocus = group
        applyPendingGroupFocus()
        publish()
    }

    /// Focuses `preferred` when it is reachable, else the first item of `group` in reading order.
    /// Returns whether focus moved. Under a sheet or the pill it is parked.
    @discardableResult
    func focus(inGroup group: String, preferring preferred: String? = nil) -> Bool {
        let target = preferred.flatMap { pageGraph.isReachable($0) && pageGraph.group(of: $0) == group ? $0 : nil }
            ?? reachableIDs(inGroup: group).first
        guard let target, pageGraph.focus(target) else { return false }
        if region != .page { pageGraph.park() }
        publish()
        return true
    }

    /// The page's reachable items in `group`, in reading order.
    func reachableIDs(inGroup group: String) -> [String] {
        pageGraph.reachable.filter { pageGraph.group(of: $0) == group }
    }

    func isReachable(_ id: String) -> Bool {
        pageGraph.isReachable(id)
    }

    /// Focuses a side sheet item, now or as soon as it is laid out: the current option when a
    /// sheet shows a new list, the row it came from when it goes back. Dropped when the sheet
    /// closes.
    func requestSheetFocus(_ id: String) {
        pendingSheetFocus = id
        applyPendingSheetFocus()
        publish()
    }

    /// Registers what B does while a side sheet is open. Returns a token for `clearSheetDismiss`.
    @discardableResult
    func setSheetDismiss(_ dismiss: @escaping () -> Void) -> UUID {
        let token = UUID()
        sheetDismiss = (token, dismiss)
        return token
    }

    func clearSheetDismiss(token: UUID) {
        if sheetDismiss?.token == token { sheetDismiss = nil }
    }

    /// A side sheet opened or was told to close. Closing hands focus back at once, while the
    /// sheet is still sliding out.
    func sheetPresentationChanged(_ presented: Bool) {
        sheetClosing = !presented
        guard !presented else { return }
        updateSheet()
        publish()
    }

    /// B while a side sheet is open: closes it. Returns whether there was one to close.
    @discardableResult
    func dismissSheet() -> Bool {
        guard let sheetDismiss else { return false }
        sheetDismiss.dismiss()
        return true
    }

    // MARK: Input

    /// Moves focus one step. Down past the page's edge moves to the pill; up from the pill
    /// returns to the page's parked item. Returns false when a press on the page met its edge
    /// without going anywhere, so the page can hand focus on (Settings' rows to its sections).
    @discardableResult
    func move(_ direction: ConsoleDirection) -> Bool {
        defer { publish() }
        switch region {
        case .page:
            switch pageGraph.move(direction) {
            case .edge(.down), .empty:
                guard direction == .down else { return false }
                return enterPill()
            case .edge:
                return false
            case .moved, .adjust:
                return true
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
        case .sheet:
            _ = sheetGraph.move(direction)
        }
        return true
    }

    /// A on the focused item.
    func activate() {
        guard let focusedID else { return }
        actions[focusedID]?.actions.activate()
    }

    /// X or Menu on the focused item. Returns whether the item has a context action.
    @discardableResult
    func context() -> Bool {
        guard let focusedID, let context = actions[focusedID]?.actions.context else { return false }
        context()
        return true
    }

    /// Y on the focused item (Library's Add to favourites). Returns whether the item has one.
    @discardableResult
    func secondary() -> Bool {
        guard let focusedID, let secondary = actions[focusedID]?.actions.secondary else { return false }
        secondary()
        return true
    }

    /// Left (-1) or Right (+1) on the focused item when it adjusts a value (a settings row).
    /// Returns whether it does; otherwise the press is a move.
    @discardableResult
    func adjust(_ delta: Int) -> Bool {
        guard region != .pill, let focusedID, let adjust = actions[focusedID]?.actions.adjust else { return false }
        adjust(delta)
        return true
    }

    /// Focus returns to the page, as LB and RB leave it.
    func focusPage() {
        guard region == .pill else { return }
        region = .page
        _ = pageGraph.claimFocus()
        publish()
    }

    // MARK: Private

    private func mutateGraph(_ region: ConsoleFocusRegion, _ body: (inout ControllerFocusGraph<String>) -> Void) {
        switch region {
        case .page: body(&pageGraph)
        case .pill: body(&pillGraph)
        case .sheet: body(&sheetGraph)
        }
    }

    /// A sheet's items appearing take focus, parking the page's (or the pill's) item; their
    /// going returns it.
    private func updateSheet() {
        let open = !sheetClosing && !sheetGraph.reachable.isEmpty
        if open, region != .sheet {
            regionBeforeSheet = region
            if region == .page { pageGraph.park() } else { pillGraph.park() }
            region = .sheet
            _ = sheetGraph.claimFocus()
        } else if !open, region == .sheet {
            pendingSheetFocus = nil
            region = regionBeforeSheet
            sheetGraph = ControllerFocusGraph(navigation: .spatial)
            if region == .page { _ = pageGraph.claimFocus() } else { _ = pillGraph.claimFocus() }
        }
    }

    private func applyPendingFocus() {
        guard let pending = pendingFocus, pageGraph.focus(pending) else { return }
        pendingFocus = nil
        if region != .page { pageGraph.park() }
    }

    private func applyPendingGroupFocus() {
        guard pendingFocus == nil, let group = pendingGroupFocus,
              let first = reachableIDs(inGroup: group).first, pageGraph.focus(first) else { return }
        pendingGroupFocus = nil
        if region != .page { pageGraph.park() }
    }

    private func applyPendingSheetFocus() {
        guard region == .sheet, let pending = pendingSheetFocus, sheetGraph.focus(pending) else { return }
        pendingSheetFocus = nil
    }

    private func switchPage(to newPage: String) {
        if let page, let last = pageGraph.focused ?? pageGraph.parked {
            remembered[page] = last
        }
        page = newPage
        pageGraph = ControllerFocusGraph(navigation: .spatial)
        known[.page] = []
        pendingRestore = remembered[newPage]
        pendingFocus = nil
    }

    /// A page with nothing focused focuses its remembered item, or its first. While the pill has
    /// focus that item is parked instead. An open sheet whose focused item went (Reset all once
    /// nothing is left to reset) focuses its first.
    private func settleFocus() {
        if region == .sheet, sheetGraph.focused == nil { _ = sheetGraph.claimFocus() }
        guard pageGraph.focused == nil, pageGraph.parked == nil, !pageGraph.reachable.isEmpty else { return }
        if let restore = pendingRestore, pageGraph.focus(restore) {
            pendingRestore = nil
        } else {
            _ = pageGraph.claimFocus()
        }
        if region != .page { pageGraph.park() }
    }

    @discardableResult
    private func enterPill() -> Bool {
        guard !pillGraph.reachable.isEmpty else { return false }
        pageGraph.park()
        region = .pill
        if let pillHome, pillGraph.focus(pillHome) { return true }
        _ = pillGraph.claimFocus()
        return true
    }

    private func publish() {
        let focused: String?
        switch region {
        case .page: focused = pageGraph.focused
        case .pill: focused = pillGraph.focused
        case .sheet: focused = sheetGraph.focused
        }
        if focusedID != focused { focusedID = focused }
        let parked = region != .page ? pageGraph.parked : nil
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
    var group: String?
    var enabled = true
    let onActivate: () -> Void
    let onContext: (() -> Void)?
    let onSecondary: (() -> Void)?
    var onAdjust: ((Int) -> Void)?

    @Environment(\.consoleFocusNavigator) private var navigator
    @State private var token: UUID?
    /// The actions the navigator calls, brought up to date on every redraw.
    @State private var actions = ConsoleFocusActions(activate: {})

    func body(content: Content) -> some View {
        actions.activate = onActivate
        actions.context = onContext
        actions.secondary = onSecondary
        actions.adjust = onAdjust
        return content
            .id(id)
            .anchorPreference(key: ConsoleFocusAnchorKey.self, value: .bounds) {
                // A disabled item is no stop: focus passes over it, as desktop's disabled buttons.
                enabled ? [ConsoleFocusAnchor(id: id, region: region, group: group, anchor: $0)] : []
            }
            .onAppear {
                token = navigator?.register(id, actions: actions)
            }
            .onDisappear {
                if let token { navigator?.unregister(id, token: token) }
            }
    }
}

/// Scrolls the focused item of `region` into view as focus moves (§5.3).
private struct ConsoleScrollFollowsFocus: ViewModifier {
    @ObservedObject var navigator: ConsoleFocusNavigator
    let region: ConsoleFocusRegion
    let scroller: ScrollViewProxy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.onChangeCompat(of: navigator.focusedID) { id in
            guard let id, navigator.region == region else { return }
            withAnimation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion)) {
                scroller.scrollTo(id)
            }
        }
    }
}

extension View {
    /// Keeps the focused item of `region` scrolled into view. Does nothing without a navigator
    /// (outside the console shell).
    @ViewBuilder
    func consoleScrollFollowsFocus(_ navigator: ConsoleFocusNavigator?, region: ConsoleFocusRegion,
                                   scroller: ScrollViewProxy) -> some View {
        if let navigator {
            modifier(ConsoleScrollFollowsFocus(navigator: navigator, region: region, scroller: scroller))
        } else {
            self
        }
    }

    /// Makes this view a stop for console focus (§5.3): A calls `onActivate`, X (and Menu, on the
    /// pages that bind it) calls `onContext`, Y calls `onSecondary`, Left and Right call
    /// `onAdjust` where the page routes them (`ConsoleFocusNavigator.adjust`). The view's id is
    /// `id`, so a `ScrollViewReader` can bring it into view. Read the drawn state from
    /// `ConsoleFocusNavigator.focus(of:)`. While `enabled` is false the view is no stop. Spatial
    /// moves stay within `group`.
    func consoleFocusable(id: String, region: ConsoleFocusRegion = .page, group: String? = nil,
                          enabled: Bool = true, onActivate: @escaping () -> Void,
                          onContext: (() -> Void)? = nil, onSecondary: (() -> Void)? = nil,
                          onAdjust: ((Int) -> Void)? = nil) -> some View {
        modifier(ConsoleFocusable(id: id, region: region, group: group, enabled: enabled, onActivate: onActivate,
                                  onContext: onContext, onSecondary: onSecondary, onAdjust: onAdjust))
    }

    /// Resolves the console focusables below this view and hands their frames to `navigator`.
    func consoleFocusFrames(_ navigator: ConsoleFocusNavigator, page: String, pillHome: String?) -> some View {
        overlayPreferenceValue(ConsoleFocusAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let frames = anchors.map {
                    ConsoleFocusFrame(id: $0.id, region: $0.region, rect: proxy[$0.anchor], group: $0.group)
                }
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
