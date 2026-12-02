import CoreGraphics

/// The focus core the controller navigators share: which items the D-pad can reach, the order it
/// visits them in, and where a press lands. It knows only ids, frames and two flags per item, so
/// it is a value that tests can drive without views.
///
/// An item is reachable when it is registered, enabled and has a frame. Frames and registrations
/// arrive separately (a view reports its frame through a preference, which can come before or
/// after it registers), so each is kept until the item is removed.
///
/// Two ways to move:
/// - `readingOrder`: items are read in rows, top to bottom and left to right within a row, and
///   every press steps one item along that list. The in-stream HUD's lists use it.
/// - `spatial`: a press goes to the nearest item that way on screen, so a grid moves by rows and
///   columns and a tile spanning two columns is one stop. Left and right stay within the row and
///   up and down take the nearest row, then the closest item in it, as the desktop console grid
///   does (`HomeScreen.qml` `directionalIndex`).
///
/// Items can belong to a group (console Settings' sections and rows panes): a spatial move stays
/// within the focused item's group, so a pane is one column however the other one lines up.
///
/// Neither wraps: a press past the last item leaves focus where it is and reports the edge, so the
/// owner can hand focus elsewhere (the console nav pill) and `park()` it here.
struct ControllerFocusGraph<ID: Hashable> {
    enum Direction: Equatable { case up, down, left, right }

    enum Navigation: Equatable { case readingOrder, spatial }

    enum Outcome: Equatable {
        /// Focus moved to this item, or landed on it from nothing.
        case moved(ID)
        /// The focused item is adjustable and was pressed left (-1) or right (+1).
        case adjust(ID, Double)
        /// Nothing is that way; focus stays where it is.
        case edge(Direction)
        /// Nothing is reachable.
        case empty
    }

    /// Layout slack, in points. Centres this close vertically share a row in reading order,
    /// and frames that overlap by up to this much still count as beside each other.
    static var tolerance: CGFloat { 8 }

    var navigation: Navigation
    /// The item the D-pad acts on.
    private(set) var focused: ID?
    /// The item focus left from when it moved out of the graph; it shows the parked style and
    /// takes focus back first.
    private(set) var parked: ID?

    private struct Item {
        var enabled: Bool
        var adjustable: Bool
        var group: String?
    }
    private var items: [ID: Item] = [:]
    private var frames: [ID: CGRect] = [:]

    init(navigation: Navigation = .readingOrder) {
        self.navigation = navigation
    }

    // MARK: Items

    /// Adds an item or updates its flags. An adjustable item (a slider, a segmented control) takes
    /// left and right as adjustments instead of moves. Spatial moves stay within `group`.
    mutating func register(_ id: ID, enabled: Bool, adjustable: Bool = false, group: String? = nil) {
        items[id] = Item(enabled: enabled, adjustable: adjustable, group: group)
    }

    mutating func setFrame(_ frame: CGRect, for id: ID) {
        frames[id] = frame
    }

    func frame(of id: ID) -> CGRect? { frames[id] }

    /// Forgets the item. Focus on it is dropped, so the next press starts again.
    mutating func remove(_ id: ID) {
        items[id] = nil
        frames[id] = nil
        if focused == id { focused = nil }
        if parked == id { parked = nil }
    }

    func isReachable(_ id: ID) -> Bool {
        items[id]?.enabled == true && frames[id] != nil
    }

    func isAdjustable(_ id: ID) -> Bool {
        items[id]?.adjustable == true
    }

    func group(of id: ID) -> String? {
        items[id]?.group
    }

    /// Every reachable item, in reading order.
    var reachable: [ID] {
        items.keys.filter(isReachable).sorted {
            let a = frames[$0]!, b = frames[$1]!
            if abs(a.midY - b.midY) < Self.tolerance { return a.midX < b.midX }
            return a.midY < b.midY
        }
    }

    /// Where each reachable item was laid out.
    var reachableFrames: [CGRect] {
        items.keys.compactMap { isReachable($0) ? frames[$0] : nil }
    }

    // MARK: Focus

    /// Focuses `id` when it is reachable, for a touch or a page restoring its place. Returns
    /// whether focus moved there.
    @discardableResult
    mutating func focus(_ id: ID) -> Bool {
        guard isReachable(id) else { return false }
        focused = id
        parked = nil
        return true
    }

    /// The focused item, when it is still reachable.
    ///
    /// Otherwise focus lands on the parked item when that is still reachable, or else on the first
    /// item in reading order, and this returns nil: the press that woke focus does nothing more,
    /// so it never activates a control the person has not seen focused. With nothing reachable,
    /// focus is left as it is.
    mutating func claimFocus() -> ID? {
        if let focused, isReachable(focused) { return focused }
        let order = reachable
        guard let first = order.first else { return nil }
        if let parked, isReachable(parked) { focused = parked } else { focused = first }
        parked = nil
        return nil
    }

    /// Moves focus one step, or adjusts the focused item on left and right.
    mutating func move(_ direction: Direction) -> Outcome {
        guard let current = claimFocus() else {
            // claimFocus() leaves a stale `focused` alone when nothing is reachable; that is
            // still `.empty`, never a move onto an item the D-pad cannot reach.
            return focused.flatMap { isReachable($0) ? .moved($0) : nil } ?? .empty
        }
        if direction == .left || direction == .right, isAdjustable(current) {
            return .adjust(current, direction == .left ? -1 : 1)
        }
        let target: ID?
        switch navigation {
        case .readingOrder: target = readingOrderTarget(from: current, direction)
        case .spatial: target = spatialTarget(from: current, direction)
        }
        guard let target else { return .edge(direction) }
        focused = target
        return .moved(target)
    }

    /// Focus leaves the graph (to the nav pill, say). The focused item is remembered as parked and
    /// takes focus back on the next `claimFocus()`.
    mutating func park() {
        guard let focused else { return }
        parked = focused
        self.focused = nil
    }

    // MARK: Moves

    private func readingOrderTarget(from current: ID, _ direction: Direction) -> ID? {
        let order = reachable
        guard let index = order.firstIndex(of: current) else { return nil }
        let next = direction == .up || direction == .left ? index - 1 : index + 1
        return order.indices.contains(next) ? order[next] : nil
    }

    private struct Candidate {
        let id: ID
        /// Distance along the press: the gap between the two frames, 0 when they touch.
        let primary: CGFloat
        /// Distance across the press: the gap between the frames' spans, 0 when they overlap.
        let secondary: CGFloat
        /// Distance between the centres across the press.
        let tertiary: CGFloat
        /// Position in reading order, the last tie-break.
        let rank: Int
    }

    private func spatialTarget(from current: ID, _ direction: Direction) -> ID? {
        guard let origin = frames[current] else { return nil }
        let slack = Self.tolerance
        let group = items[current]?.group
        var candidates: [Candidate] = []
        for (rank, id) in reachable.enumerated() where id != current && items[id]?.group == group {
            let frame = frames[id]!
            switch direction {
            case .left, .right:
                // Same row only: the frames must share some height.
                let shared = min(origin.maxY, frame.maxY) - max(origin.minY, frame.minY)
                guard shared > slack else { continue }
                let gap = direction == .right ? frame.minX - origin.maxX : origin.minX - frame.maxX
                guard gap >= -slack else { continue }
                candidates.append(Candidate(id: id, primary: max(gap, 0), secondary: 0,
                                            tertiary: abs(frame.midY - origin.midY), rank: rank))
            case .up, .down:
                let gap = direction == .down ? frame.minY - origin.maxY : origin.minY - frame.maxY
                guard gap >= -slack else { continue }
                let apart = max(frame.minX - origin.maxX, origin.minX - frame.maxX)
                candidates.append(Candidate(id: id, primary: max(gap, 0), secondary: max(apart, 0),
                                            tertiary: abs(frame.midX - origin.midX), rank: rank))
            }
        }
        // The nearest row (or column) first, with slack for frames that are not quite aligned.
        guard let nearest = candidates.map(\.primary).min() else { return nil }
        return candidates.filter { $0.primary <= nearest + slack }.min { a, b in
            if abs(a.secondary - b.secondary) > 0.5 { return a.secondary < b.secondary }
            if abs(a.tertiary - b.tertiary) > 0.5 { return a.tertiary < b.tertiary }
            return a.rank < b.rank
        }?.id
    }
}
