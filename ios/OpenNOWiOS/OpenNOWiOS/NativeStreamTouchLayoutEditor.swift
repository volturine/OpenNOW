import SwiftUI

#if os(iOS) && canImport(WebRTC)
/// One on-screen control as it is placed on the screen now.
struct TouchLayoutControl: Identifiable, Equatable {
    let id: String
    let label: String
    /// Drawn size before `scale`.
    let size: CGSize
    let scale: Double
    let center: CGPoint
    /// The control on the other side that mirrors this one.
    var counterpart: String?

    var frame: CGRect {
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }
}

/// Turns saved layout points into screen positions and back.
struct TouchLayoutGeometry {
    let safeRect: CGRect
    let settings: TouchSettings

    init(container: CGSize, insets: EdgeInsets, settings: TouchSettings) {
        let margin = 8 + max(settings.edgePadding, 0)
        let left = insets.leading + margin, top = insets.top + margin
        safeRect = CGRect(
            x: left, y: top,
            width: max(1, container.width - left - insets.trailing - margin),
            height: max(1, container.height - top - insets.bottom - margin - max(settings.bottomPadding, 0))
        )
        self.settings = settings
    }

    func center(for point: TouchControlPoint, size: CGSize) -> CGPoint {
        let offset = settings.sideOffset(for: point)
        return clamped(CGPoint(x: safeRect.minX + safeRect.width * point.x + offset.width,
                               y: safeRect.minY + safeRect.height * point.y + offset.height), size: size)
    }

    /// The point that puts a control back at `center`. The left and right offsets depend on the
    /// point's own side, so a place between two sides may be out of reach; the nearest one is used.
    func point(for center: CGPoint) -> TouchControlPoint {
        let sides = [0...0.4.nextDown, 0.4...0.6.nextDown, 0.6...1]
        let candidates = sides.map { side -> (point: TouchControlPoint, distance: CGFloat) in
            let offset = settings.sideOffset(for: TouchControlPoint(x: side.lowerBound, y: 0))
            let point = TouchControlPoint(
                x: min(max((center.x - offset.width - safeRect.minX) / safeRect.width, side.lowerBound), side.upperBound),
                y: min(max((center.y - offset.height - safeRect.minY) / safeRect.height, 0), 1))
            let placed = self.center(for: point, size: .zero)
            return (point, hypot(placed.x - center.x, placed.y - center.y))
        }
        return candidates.min { $0.distance < $1.distance }!.point
    }

    func clamped(_ center: CGPoint, size: CGSize) -> CGPoint {
        func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
            lower <= upper ? min(max(value, lower), upper) : (lower + upper) / 2
        }
        return CGPoint(x: clamp(center.x, safeRect.minX + size.width / 2, safeRect.maxX - size.width / 2),
                       y: clamp(center.y, safeRect.minY + size.height / 2, safeRect.maxY - size.height / 2))
    }

    func mirrored(_ center: CGPoint) -> CGPoint { CGPoint(x: 2 * safeRect.midX - center.x, y: center.y) }

    /// Places a control saved at `point`.
    func control(_ id: String, _ label: String, at point: TouchControlPoint, size: CGSize,
                 in layout: TouchControlLayout, counterpart: String? = nil) -> TouchLayoutControl {
        let scale = layout.scale * layout.controlScale(id)
        let scaled = CGSize(width: size.width * scale, height: size.height * scale)
        return TouchLayoutControl(id: id, label: label, size: size, scale: scale,
                                  center: center(for: point, size: scaled), counterpart: counterpart)
    }
}

/// A move or resize in progress.
struct TouchLayoutEdit: Equatable {
    enum Change: Equatable { case move(CGPoint), resize(Double) }
    enum Guide: Hashable { case vertical(CGFloat), horizontal(CGFloat) }

    let id: String
    let change: Change
    var guides: [Guide] = []

    static let snapDistance: CGFloat = 6

    /// Moves `control` to `proposed`, pulled onto the screen's middle or a line shared with another
    /// control when it is within a few points of one.
    static func moving(_ control: TouchLayoutControl, to proposed: CGPoint, among controls: [TouchLayoutControl],
                       mirroring: Bool, geometry: TouchLayoutGeometry) -> TouchLayoutEdit {
        let size = control.frame.size
        let start = geometry.clamped(proposed, size: size)
        // A mirrored counterpart moves along, so it is not a fixed line to snap to.
        let others = controls.filter { $0.id != control.id && !(mirroring && $0.id == control.counterpart) }.map(\.frame)
        var columns = [(geometry.safeRect.midX, geometry.safeRect.midX)]
        var rows = [(geometry.safeRect.midY, geometry.safeRect.midY)]
        if !mirroring, let counterpart = controls.first(where: { $0.id == control.counterpart }) {
            let x = geometry.mirrored(counterpart.center).x
            columns.append((x, x))
        }
        for frame in others {
            columns += [(frame.midX, frame.midX), (frame.minX + size.width / 2, frame.minX), (frame.maxX - size.width / 2, frame.maxX)]
            rows += [(frame.midY, frame.midY), (frame.minY + size.height / 2, frame.minY), (frame.maxY - size.height / 2, frame.maxY)]
        }
        // Each candidate is the centre to snap to and the line that explains it.
        func nearest(_ value: CGFloat, _ candidates: [(CGFloat, CGFloat)]) -> (CGFloat, CGFloat)? {
            candidates.filter { abs($0.0 - value) <= snapDistance }.min { abs($0.0 - value) < abs($1.0 - value) }
        }
        let column = nearest(start.x, columns), row = nearest(start.y, rows)
        // Where the saved point will really put it, so the drag shows what it leaves behind.
        let center = geometry.center(for: geometry.point(for: CGPoint(x: column?.0 ?? start.x, y: row?.0 ?? start.y)), size: size)
        var guides: [Guide] = []
        if let column, abs(center.x - column.0) < 0.5 { guides.append(.vertical(column.1)) }
        if let row, abs(center.y - row.0) < 0.5 { guides.append(.horizontal(row.1)) }
        return TouchLayoutEdit(id: control.id, change: .move(center), guides: guides)
    }

    /// `layout` with this edit made, and made on the other side too when mirroring.
    func applied(to layout: TouchControlLayout, controls: [TouchLayoutControl], mirroring: Bool,
                 geometry: TouchLayoutGeometry) -> TouchControlLayout {
        var layout = layout
        let counterpart = mirroring ? controls.first { $0.id == id }?.counterpart : nil
        switch change {
        case let .move(center):
            layout.setPoint(geometry.point(for: center), for: id)
            if let counterpart { layout.setPoint(geometry.point(for: geometry.mirrored(center)), for: counterpart) }
        case let .resize(scale):
            layout.setControlScale(scale, for: id)
            if let counterpart { layout.setControlScale(scale, for: counterpart) }
        }
        return layout
    }
}

/// Draws the controls and, while editing, lets the player select, move and resize them.
struct NativeStreamTouchLayoutCanvas<Content: View>: View {
    let layout: TouchControlLayout
    let geometry: TouchLayoutGeometry
    let containerSize: CGSize
    let editing: Bool
    let controls: (TouchControlLayout) -> [TouchLayoutControl]
    let onLayoutChange: (TouchControlLayout) -> Void
    let onReset: () -> Void
    let onDone: () -> Void
    @ViewBuilder let content: (TouchLayoutControl) -> Content

    @State private var selected: String?
    @State private var mirroring: Bool
    @State private var history: [TouchControlLayout] = []
    /// Where the player put the toolbar; nil until they move it.
    @State private var toolbarCenter: CGPoint?
    @GestureState private var toolbarDrag = CGSize.zero
    /// Resets itself when iOS cancels the touch, so an interrupted drag changes nothing.
    @GestureState private var edit: TouchLayoutEdit?

    init(layout: TouchControlLayout, geometry: TouchLayoutGeometry, containerSize: CGSize, editing: Bool,
         mirrorsByDefault: Bool, controls: @escaping (TouchControlLayout) -> [TouchLayoutControl],
         onLayoutChange: @escaping (TouchControlLayout) -> Void, onReset: @escaping () -> Void,
         onDone: @escaping () -> Void, @ViewBuilder content: @escaping (TouchLayoutControl) -> Content) {
        self.layout = layout
        self.geometry = geometry
        self.containerSize = containerSize
        self.editing = editing
        self.controls = controls
        self.onLayoutChange = onLayoutChange
        self.onReset = onReset
        self.onDone = onDone
        self.content = content
        _mirroring = State(initialValue: mirrorsByDefault)
    }

    var body: some View {
        let resting = controls(layout)
        let shown = edit.map { controls($0.applied(to: layout, controls: resting, mirroring: mirroring, geometry: geometry)) } ?? resting
        ZStack {
            if editing {
                Color.black.opacity(0.25)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = nil }
                    .accessibilityHidden(true)
            }
            ForEach(shown) { control in
                controlView(control, resting: resting.first { $0.id == control.id } ?? control, all: resting)
            }
            if editing {
                guides
                if let control = shown.first(where: { $0.id == selected }) {
                    resizeHandle(control, resting: resting.first { $0.id == control.id } ?? control)
                }
                toolbar(shown.first { $0.id == selected }, resting: resting)
            }
        }
        .onChangeCompat(of: editing) { _ in
            selected = nil
            history = []
        }
        .onChangeCompat(of: edit?.guides ?? []) { if !$0.isEmpty { Haptics.selection() } }
    }

    private func controlView(_ control: TouchLayoutControl, resting: TouchLayoutControl,
                             all: [TouchLayoutControl]) -> some View {
        let isSelected = editing && selected == control.id
        return content(control)
            .frame(width: control.size.width, height: control.size.height)
            .allowsHitTesting(!editing)
            .opacity(editing ? max(layout.opacity, 0.82) : layout.opacity)
            .overlay {
                if editing {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : .white.opacity(0.45),
                                      style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [5, 4]))
                        .contentShape(Rectangle())
                }
            }
            // Attach the gesture before position expands the control to the entire viewport.
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($edit) { value, state, _ in state = move(resting, by: value.translation, among: all) }
                    .onChanged { _ in if selected != control.id { selected = control.id } }
                    .onEnded { value in
                        if let edit = move(resting, by: value.translation, among: all) { commit(edit, controls: all) }
                    },
                including: editing ? .all : .subviews
            )
            .accessibilityLabel(control.label)
            .accessibilityHint(editing ? "Drag to move this control" : "")
            .scaleEffect(control.scale)
            .position(control.center)
            .zIndex(isSelected ? 2 : 1)
    }

    /// Nil for a touch that has barely moved: that is a tap, which only selects.
    private func move(_ control: TouchLayoutControl, by translation: CGSize,
                      among all: [TouchLayoutControl]) -> TouchLayoutEdit? {
        guard hypot(translation.width, translation.height) >= 3 else { return nil }
        return .moving(control, to: CGPoint(x: control.center.x + translation.width, y: control.center.y + translation.height),
                       among: all, mirroring: mirroring, geometry: geometry)
    }

    private func resizeHandle(_ control: TouchLayoutControl, resting: TouchLayoutControl) -> some View {
        let all = controls(layout)
        return Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Color.accentColor, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($edit) { value, state, _ in state = resize(resting, by: value.translation) }
                    .onEnded { value in
                        if let edit = resize(resting, by: value.translation) { commit(edit, controls: all) }
                    }
            )
            .accessibilityHidden(true) // The size slider does the same.
            .position(x: control.frame.maxX, y: control.frame.maxY)
            .zIndex(3)
    }

    /// The corner follows the finger along the control's diagonal while its centre stays put.
    private func resize(_ control: TouchLayoutControl, by translation: CGSize) -> TouchLayoutEdit? {
        guard hypot(translation.width, translation.height) >= 3 else { return nil }
        let corner = CGSize(width: control.frame.width / 2, height: control.frame.height / 2)
        let ratio = 1 + (translation.width * corner.width + translation.height * corner.height)
            / (corner.width * corner.width + corner.height * corner.height)
        let scale = (layout.controlScale(control.id) * ratio / 0.05).rounded() * 0.05
        let range = TouchControlLayout.controlScaleRange
        return TouchLayoutEdit(id: control.id, change: .resize(min(max(scale, range.lowerBound), range.upperBound)))
    }

    private func commit(_ edit: TouchLayoutEdit, controls: [TouchLayoutControl]) {
        remember()
        onLayoutChange(edit.applied(to: layout, controls: controls, mirroring: mirroring, geometry: geometry))
    }

    private func remember() {
        guard history.last != layout else { return }
        history = history.suffix(49) + [layout]
    }

    private var guides: some View {
        ForEach(edit?.guides ?? [], id: \.self) { guide in
            switch guide {
            case let .vertical(x):
                Rectangle().fill(Color.accentColor).frame(width: 1).position(x: x, y: containerSize.height / 2)
            case let .horizontal(y):
                Rectangle().fill(Color.accentColor).frame(height: 1).position(x: containerSize.width / 2, y: y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func toolbar(_ control: TouchLayoutControl?, resting: [TouchLayoutControl]) -> some View {
        let scale = control.map { control -> Double in
            if case let .resize(scale) = edit?.change { return scale }
            return layout.controlScale(control.id)
        }
        let size = CGSize(width: min(max(containerSize.width - 24, 1), 350), height: 112)
        let center = toolbarCenter ?? CGPoint(x: containerSize.width / 2, y: containerSize.height * 0.4)
        func moved(by translation: CGSize) -> CGPoint {
            geometry.clamped(CGPoint(x: center.x + translation.width, y: center.y + translation.height), size: size)
        }
        return VStack(spacing: 8) {
            Capsule().fill(.secondary).frame(width: 36, height: 4).accessibilityHidden(true)
            if let control, let scale {
                HStack(spacing: 10) {
                    Text(control.label).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 110, alignment: .leading)
                    Slider(value: Binding(get: { scale }, set: { value in
                        onLayoutChange(TouchLayoutEdit(id: control.id, change: .resize(value))
                            .applied(to: layout, controls: resting, mirroring: mirroring, geometry: geometry))
                    }), in: TouchControlLayout.controlScaleRange, step: 0.05) { began in if began { remember() } }
                        .accessibilityLabel("Size")
                    Text(scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                .font(.subheadline.weight(.semibold))
                .frame(height: 32)
            } else {
                Label("Drag a control to move it. Tap it to resize.", systemImage: "hand.draw")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(height: 32)
            }
            HStack(spacing: 10) {
                Toggle(isOn: $mirroring) {
                    Label("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                .toggleStyle(.button)
                Spacer(minLength: 0)
                Button {
                    if let previous = history.popLast() { onLayoutChange(previous) }
                } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.bordered)
                    .disabled(history.isEmpty)
                    .accessibilityLabel("Undo")
                Button(role: .destructive) {
                    remember()
                    onReset()
                } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Reset layout")
                Button("Done", action: onDone).buttonStyle(.borderedProminent)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(width: size.width)
        // It can cover controls on a small screen, so it can be moved aside.
        .gesture(
            DragGesture(coordinateSpace: .global)
                .updating($toolbarDrag) { value, state, _ in state = value.translation }
                .onEnded { toolbarCenter = moved(by: $0.translation) }
        )
        // Out of the way while something is being dragged underneath.
        .opacity(edit == nil ? 1 : 0.2)
        .allowsHitTesting(edit == nil)
        .position(moved(by: toolbarDrag))
        .zIndex(100)
    }
}
#endif
