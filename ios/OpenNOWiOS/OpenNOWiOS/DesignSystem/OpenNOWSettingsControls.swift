import SwiftUI

// MARK: - Row style

/// Settings row (§2): at least 60 pt, title in `rowTitle`, description in `caption` `textMuted`
/// (three lines at most). The control sits trailing (at most 300 pt wide) at regular width and
/// is stacked under the label at compact width. `trailingOnCompact` keeps a small control, such
/// as a switch, beside the label on iPhone too.
///
/// `inForm` is the variant Settings applies to a whole `Form` (§6.5): the form already insets
/// its rows, so the row adds no margins of its own, a bare label (`LabeledContent("Used",
/// value:)`) gets `rowTitle` and a bare value `textMuted`, and at compact width the control
/// stays beside the label when both fit there, so short values and pickers read on one line.
/// `stacksOnCompact` keeps a control that wants the width, such as a slider, under the label.
///
/// Use with `LabeledContent { control } label: { OpenNOWSettingLabel(...) }`.
struct OpenNOWSettingsRowStyle: LabeledContentStyle {
    var trailingOnCompact = false
    var inForm = false
    var stacksOnCompact = false

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, trailingOnCompact: trailingOnCompact, inForm: inForm,
                stacksOnCompact: stacksOnCompact)
    }

    private struct RowBody: View {
        let configuration: LabeledContentStyleConfiguration
        let trailingOnCompact: Bool
        let inForm: Bool
        let stacksOnCompact: Bool

        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.openNowTheme) private var theme

        private var stacked: Bool {
            dynamicTypeSize.isAccessibilitySize || (horizontalSizeClass != .regular && !trailingOnCompact)
        }

        private var label: some View {
            configuration.label
                .font(.openNow.rowTitle)
                .foregroundStyle(theme.label)
        }

        private var content: some View {
            configuration.content
                .font(.openNow.body)
                .foregroundStyle(theme.textMuted)
        }

        private var stackedBody: some View {
            VStack(alignment: .leading, spacing: inForm ? 10 : 12) {
                label
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        private var trailingBody: some View {
            HStack(spacing: 16) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                content
                    .frame(maxWidth: 300, alignment: .trailing)
                    .fixedSize(horizontal: trailingOnCompact, vertical: false)
            }
        }

        var body: some View {
            if inForm {
                Group {
                    if dynamicTypeSize.isAccessibilitySize
                        || (stacksOnCompact && horizontalSizeClass != .regular) {
                        stackedBody
                    } else if horizontalSizeClass == .regular || trailingOnCompact {
                        trailingBody
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) {
                                label.fixedSize()
                                Spacer(minLength: 0)
                                content.fixedSize()
                            }
                            stackedBody
                        }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: OpenNOWSpacing.hitTarget, alignment: .leading)
            } else {
                Group {
                    if stacked {
                        stackedBody
                    } else {
                        trailingBody
                    }
                }
                .padding(.horizontal, OpenNOWSpacing.rowInsetH(horizontalSizeClass))
                .padding(.vertical, OpenNOWSpacing.rowInsetV(horizontalSizeClass))
                .frame(maxWidth: .infinity, minHeight: OpenNOWSpacing.rowMinHeight, alignment: .leading)
            }
        }
    }
}

/// Title and optional description for a settings row. Console mode (`SettingRow.qml`) sets the
/// title in Nunito Black and the description in SemiBold 12.
struct OpenNOWSettingLabel: View {
    let title: String
    var description: String?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode
    @Environment(\.openNowConsoleMetrics) private var metrics

    init(_ title: String, description: String? = nil) {
        self.title = title
        self.description = description
    }

    var body: some View {
        let console = shellMode == .console
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(console ? OpenNOWFont.nunito(metrics.isPad ? 15 : 14, .black, relativeTo: .body) : .openNow.rowTitle)
                .foregroundStyle(theme.label)
            if let description {
                Text(description)
                    .font(console ? OpenNOWFont.nunito(12, .semiBold, relativeTo: .footnote) : .openNow.caption)
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(3)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 1 pt `seamSoft`, inset `rowInsetH` on both sides (§1.5).
struct OpenNOWRowDivider: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        theme.seamSoft
            .frame(height: 1)
            .padding(.horizontal, OpenNOWSpacing.rowInsetH(horizontalSizeClass))
            .accessibilityHidden(true)
    }
}

// MARK: - Form

/// Every themed `Form` (§6.5): the flat `shell` page, `panel` rows with `seamSoft` separators,
/// Nunito text, the accent, the touch switch and the settings row style. Settings and the pages
/// it opens (session history, diagnostics, the Steam Controller pages) share it.
///
/// Rows sit on `panel` rather than `glass`: these pages have no artwork behind them (§1.6), and
/// `glass` is `shell` at 72 %, which on a flat `shell` page would leave the rows invisible.
///
/// Section headers and footers take the form's body font too, so give them
/// `OpenNOWSectionHeader` and `OpenNOWFormFooter`.
struct OpenNOWForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            content.openNowFormRows()
        }
        .openNowFormChrome()
    }
}

private struct OpenNOWFormRows: ViewModifier {
    @Environment(\.openNowTheme) private var theme

    func body(content: Content) -> some View {
        content
            .listRowBackground(theme.panel)
            .listRowSeparatorTint(theme.seamSoft)
    }
}

private struct OpenNOWFormChrome: ViewModifier {
    @Environment(\.openNowTheme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(theme.shell.ignoresSafeArea())
            .font(.openNow.body)
            .tint(theme.focus)
            .toggleStyle(.openNow)
            .labeledContentStyle(OpenNOWSettingsRowStyle(inForm: true))
    }
}

extension View {
    /// The rows half of `OpenNOWForm`, for a `List` that keeps its own container: apply it to
    /// the list's sections, inside the list.
    func openNowFormRows() -> some View {
        modifier(OpenNOWFormRows())
    }

    /// The container half of `OpenNOWForm`, for a `List` that keeps its own container. A page
    /// background of its own goes before this, so it draws over the `shell`.
    func openNowFormChrome() -> some View {
        modifier(OpenNOWFormChrome())
    }
}

/// A form section's footer in `caption` `textMuted`. The form sets Nunito body text for its
/// rows, which would otherwise reach the footer too.
struct OpenNOWFormFooter<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.openNowTheme) private var theme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .font(.openNow.caption)
            .foregroundStyle(theme.textMuted)
    }
}

extension OpenNOWFormFooter where Content == Text {
    init(_ text: LocalizedStringKey) {
        self.init { Text(text) }
    }
}

// MARK: - Section header

/// `sectionHeader`: Nunito ExtraBold 12 capitals in `textMuted`.
struct OpenNOWSectionHeader: View {
    private let text: Text

    @Environment(\.openNowTheme) private var theme

    init(_ title: String) { text = Text(title) }

    /// For a title that is already a localized key, such as a table of section names.
    init(_ key: LocalizedStringKey) { text = Text(key) }

    var body: some View {
        text
            .font(.openNow.sectionHeader)
            .textCase(.uppercase)
            .tracking(OpenNOWTracking.sectionHeader)
            .foregroundStyle(theme.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Segmented

/// One option of a segmented control or stepper.
struct OpenNOWOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var isEnabled = true

    var id: Value { value }
}

/// Segmented control (§2): `controlTrack` track with a seam and 4 pt padding; chips are 36 pt
/// drawn inside 44 pt hit areas, at least 64 wide, and wrap on a 44 pt pitch with balanced rows.
/// Touch selection is `focus` / `focusText`; console selection is `face` / `faceText`.
/// Console mode (`SettingRow.qml` segments) drops the track: separate capsules 6 pt apart, idle
/// ones outlined in `face` 18 %, labels in Nunito Black.
/// `hitHeight` raises the hit area and row pitch, for the stream drawer's 48 pt targets.
struct OpenNOWSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [OpenNOWOption<Value>]
    var accessibilityLabel: String = ""
    var hitHeight: CGFloat = OpenNOWSpacing.hitTarget

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode

    var body: some View {
        let console = shellMode == .console
        OpenNOWWrapLayout(spacing: console ? 6 : 4, rowPitch: hitHeight, uniformColumns: true) {
            ForEach(options) { option in
                SegmentButton(option: option, isSelected: option.value == selection && option.isEnabled,
                              hitHeight: hitHeight) {
                    selection = option.value
                }
            }
        }
        .padding(console ? 0 : 4)
        .background(console ? Color.clear : theme.controlTrack, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            if !console {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(theme.seam, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        // In a console Settings row: Left and Right step through the options, A lists them.
        .consoleSettingsOptions(title: accessibilityLabel, selection: $selection, options: options)
    }

    private struct SegmentButton: View {
        let option: OpenNOWOption<Value>
        let isSelected: Bool
        let hitHeight: CGFloat
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text(option.label)
            }
            .buttonStyle(SegmentStyle(isSelected: isSelected, hitHeight: hitHeight))
            .disabled(!option.isEnabled)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private struct SegmentStyle: ButtonStyle {
        let isSelected: Bool
        let hitHeight: CGFloat

        func makeBody(configuration: Configuration) -> some View {
            SegmentBody(configuration: configuration, isSelected: isSelected, hitHeight: hitHeight)
        }
    }

    private struct SegmentBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        let hitHeight: CGFloat

        @Environment(\.openNowTheme) private var theme
        @Environment(\.openNowShellMode) private var shellMode
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let console = shellMode == .console
            configuration.label
                .font(OpenNOWFont.nunito(14, console ? .black : isSelected ? .extraBold : .bold, relativeTo: .subheadline))
                .foregroundStyle(isSelected ? (console ? theme.faceText : theme.focusText) : theme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    Capsule().fill(isSelected ? (console ? theme.face : theme.focus) : Color.clear)
                }
                .overlay {
                    if console && !isSelected {
                        Capsule().strokeBorder(theme.face.opacity(0.18), lineWidth: 1)
                    }
                }
                .openNowInteractive(Capsule(), isPressed: configuration.isPressed, showsHover: !isSelected)
                .frame(minWidth: 64, minHeight: hitHeight)
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

// MARK: - Toggle

/// Touch switch (`DesktopSettingsToggle.qml`): 52 × 30, `focus` when on and `raisedStrong` when
/// off; a 24 pt knob in `focusText` (on) or `textMuted` (off). Drawn inside a 44 pt hit area and
/// read by VoiceOver as a system switch. Settings rows draw their own label, so they use
/// `showsLabel: false` (`.labelsHidden()` does not reach custom styles); VoiceOver still reads
/// the toggle's label.
///
/// Console mode (`TogglePill.qml`) is 56 × 32: `mint` when on and `raisedStrong` when off, with a
/// seam and a 24 pt `face` knob.
struct OpenNOWToggleStyle: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        ToggleBody(configuration: configuration, showsLabel: showsLabel)
    }

    private struct ToggleBody: View {
        let configuration: ToggleStyleConfiguration
        let showsLabel: Bool

        @Environment(\.openNowTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.openNowShellMode) private var shellMode

        var body: some View {
            let isOn = configuration.isOn
            HStack(spacing: 12) {
                if showsLabel {
                    // A default: a label that sets its own font keeps it.
                    configuration.label
                        .font(.openNow.rowTitle)
                        .foregroundStyle(theme.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if shellMode == .console {
                    consoleTrack(isOn: isOn)
                } else {
                    touchTrack(isOn: isOn)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { configuration.isOn.toggle() }
            .opacity(isEnabled ? 1 : 0.45)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }

        private func touchTrack(isOn: Bool) -> some View {
            Capsule()
                .fill(isOn ? theme.focus : theme.raisedStrong)
                .overlay {
                    if contrast == .increased && !isOn {
                        Capsule().strokeBorder(theme.seamStrong, lineWidth: 1)
                    }
                }
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(isOn ? theme.focusText : theme.textMuted)
                        .frame(width: 24, height: 24)
                        .padding(3)
                }
                .frame(width: 52, height: 30)
                .openNowInteractive(Capsule(), showsHover: false)
                .frame(minWidth: 52, minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
                .animation(OpenNOWMotionToken.toggle.animation(reduceMotion: reduceMotion), value: isOn)
        }

        private func consoleTrack(isOn: Bool) -> some View {
            Capsule()
                .fill(isOn ? theme.mint : theme.raisedStrong)
                .overlay(Capsule().strokeBorder(contrast == .increased ? theme.seamStrong : theme.seam, lineWidth: 1))
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(theme.face)
                        .frame(width: 24, height: 24)
                        .padding(4)
                }
                .frame(width: 56, height: 32)
                .frame(minWidth: 56, minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
                .animation(OpenNOWMotionToken.toggle.animation(reduceMotion: reduceMotion), value: isOn)
        }
    }
}

extension ToggleStyle where Self == OpenNOWToggleStyle {
    static var openNow: OpenNOWToggleStyle { OpenNOWToggleStyle() }
    /// For settings rows, whose label sits beside the control.
    static var openNowSwitchOnly: OpenNOWToggleStyle { OpenNOWToggleStyle(showsLabel: false) }
}

// MARK: - Slider

/// Slider (`DesktopSettingsSlider.qml`): an 8 pt `raisedStrong` track filled with `focus`, a
/// 22 pt `label` handle with a 2 pt `focus` border inside a 44 pt hit area, and the value in
/// `monoValue`, right-aligned in a column as wide as the longest value.
///
/// Give `steps` to snap to an index list (for example the bitrate ladder); otherwise it moves
/// over `range` by `step`. `hitHeight` raises the hit area, for the stream drawer's 48 pt targets.
/// `showsValue: false` leaves the value to the caller (beside a row title, say), so the track
/// takes the whole width.
struct OpenNOWSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double?
    var steps: [Double]?
    var accessibilityLabel: String
    var hitHeight: CGFloat
    var showsValue: Bool
    var format: (Double) -> String

    @Environment(\.openNowTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.openNowInteractionPreview) private var preview

    init(value: Binding<Double>, in range: ClosedRange<Double> = 0...1, step: Double? = nil,
         steps: [Double]? = nil, accessibilityLabel: String, hitHeight: CGFloat = OpenNOWSpacing.hitTarget,
         showsValue: Bool = true, format: @escaping (Double) -> String) {
        _value = value
        self.range = steps.map { ($0.min() ?? 0)...($0.max() ?? 1) } ?? range
        self.step = step
        self.steps = steps
        self.accessibilityLabel = accessibilityLabel
        self.hitHeight = hitHeight
        self.showsValue = showsValue
        self.format = format
    }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        if let steps, steps.count > 1, let index = nearestIndex(to: value, in: steps) {
            return Double(index) / Double(steps.count - 1)
        }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { proxy in
                let handle: CGFloat = 22
                let travel = max(0, proxy.size.width - handle)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(theme.raisedStrong)
                        .frame(height: 8)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(theme.focus)
                        .frame(width: handle / 2 + travel * fraction, height: 8)
                    Circle()
                        .fill(theme.label)
                        .overlay(Circle().strokeBorder(theme.focus, lineWidth: 2))
                        .frame(width: handle, height: handle)
                        .scaleEffect(preview == .pressed ? 1.1 : 1)
                        .offset(x: travel * fraction)
                }
                .frame(height: hitHeight)
                .overlay {
                    // UIKit pan that only begins on a horizontal drag, so a vertical swipe on
                    // the track falls through to the scroll view and scrolls the page.
                    OpenNOWHorizontalDragArea(isEnabled: isEnabled && travel > 0) { x in
                        update(fraction: Double((x - handle / 2) / travel))
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(minWidth: 88, minHeight: hitHeight)
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(format(value))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(1)
                case .decrement: nudge(-1)
                @unknown default: break
                }
            }
            // In a console Settings row: Left and Right move it a step (`SettingsScreen.qml` stepRow).
            .consoleSettingsControl(activate: nil, adjust: { nudge($0) })

            if showsValue {
                ZStack(alignment: .trailing) {
                    ForEach(widestCandidates, id: \.self) { candidate in
                        Text(candidate).hidden()
                    }
                    Text(format(value))
                        .foregroundStyle(theme.label)
                }
                .font(.openNow.monoValue)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    /// The labels that could be widest, so the value column never jitters while dragging.
    private var widestCandidates: [String] {
        let values = steps ?? [range.lowerBound, range.upperBound]
        return Array(Set(values.map(format)))
    }

    private func update(fraction raw: Double) {
        let fraction = min(max(raw, 0), 1)
        if let steps, !steps.isEmpty {
            let index = Int((fraction * Double(steps.count - 1)).rounded())
            value = steps[index]
            return
        }
        var next = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
        if let step, step > 0 {
            next = range.lowerBound + ((next - range.lowerBound) / step).rounded() * step
        }
        value = min(max(next, range.lowerBound), range.upperBound)
    }

    private func nudge(_ direction: Int) {
        if let steps, let index = nearestIndex(to: value, in: steps) {
            value = steps[min(max(index + direction, 0), steps.count - 1)]
            return
        }
        let amount = step ?? (range.upperBound - range.lowerBound) / 20
        value = min(max(value + Double(direction) * amount, range.lowerBound), range.upperBound)
    }

    private func nearestIndex(to value: Double, in steps: [Double]) -> Int? {
        steps.indices.min { abs(steps[$0] - value) < abs(steps[$1] - value) }
    }
}

/// Touch surface for `OpenNOWSlider`: a tap jumps to where it landed and a horizontal pan
/// drags the value. The pan declines to begin when the drag is mostly vertical, which lets the
/// enclosing scroll view's pan win, as `UISlider` does inside a table.
private struct OpenNOWHorizontalDragArea: UIViewRepresentable {
    var isEnabled: Bool
    var onChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onChange = onChange
        view.isUserInteractionEnabled = isEnabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onChange: (CGFloat) -> Void

        init(onChange: @escaping (CGFloat) -> Void) { self.onChange = onChange }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed: onChange(recognizer.location(in: recognizer.view).x)
            default: break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            onChange(recognizer.location(in: recognizer.view).x)
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}

// MARK: - Stepper

/// Stepper (`DesktopSettingsStepper.qml`): a 190 × 44 capsule on `controlTrack` with a seam, two
/// 44 pt chevrons and the value in Nunito ExtraBold 15. Tapping the value opens a menu of every
/// option, with locked ones shown disabled; the chevrons step over locked options.
struct OpenNOWStepper<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [OpenNOWOption<Value>]
    var accessibilityLabel: String

    @Environment(\.openNowTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    private var currentLabel: String { options.first { $0.value == selection }?.label ?? "" }

    var body: some View {
        HStack(spacing: 0) {
            chevron("chevron.left", label: "Previous option", enabled: target(-1) != nil) { move(-1) }
            Menu {
                // Toggles rather than a Picker: a menu draws them with the same leading
                // checkmark, and unlike Picker rows they honour `.disabled` for locked options.
                // The automatic style keeps a settings section's switch style out of the menu.
                ForEach(options) { option in
                    Toggle(option.label, isOn: Binding(
                        get: { option.value == selection },
                        set: { if $0 { selection = option.value } }
                    ))
                    .disabled(!option.isEnabled)
                }
                .toggleStyle(.automatic)
                .labeledContentStyle(.automatic)
            } label: {
                Text(currentLabel)
                    .font(OpenNOWFont.nunito(15, .extraBold, relativeTo: .subheadline))
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: OpenNOWSpacing.hitTarget)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(currentLabel)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(1)
                case .decrement: move(-1)
                @unknown default: break
                }
            }
            chevron("chevron.right", label: "Next option", enabled: target(1) != nil) { move(1) }
        }
        .frame(minWidth: 190, minHeight: OpenNOWSpacing.hitTarget)
        .fixedSize(horizontal: false, vertical: true)
        .background(theme.controlTrack, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .opacity(isEnabled ? 1 : 0.45)
        // In a console Settings row: Left and Right step over the locked options, A lists them all.
        .consoleSettingsOptions(title: accessibilityLabel, selection: $selection, options: options)
    }

    private func chevron(_ symbol: String, label: String, enabled: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.textMuted)
                .opacity(enabled ? 1 : 0.3)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .openNowInteractive(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func target(_ direction: Int) -> OpenNOWOption<Value>? {
        Self.neighbour(of: selection, in: options, direction: direction)
    }

    /// The nearest enabled option in `direction` (-1 or 1). It also steps off a selection that
    /// is locked or unknown, so the chevrons never both go dead.
    static func neighbour(of selection: Value, in options: [OpenNOWOption<Value>],
                          direction: Int) -> OpenNOWOption<Value>? {
        guard let position = options.firstIndex(where: { $0.value == selection }) else {
            return direction > 0 ? options.first(where: \.isEnabled) : options.last(where: \.isEnabled)
        }
        let candidates = direction > 0
            ? Array(options[(position + 1)...])
            : Array(options[..<position].reversed())
        return candidates.first(where: \.isEnabled)
    }

    private func move(_ direction: Int) {
        if let next = target(direction) { selection = next.value }
    }
}

// MARK: - Value pill

/// A value that opens a menu (§2): 44 pt capsule, `raised` with a seam, the value in Nunito
/// Black 15 and a chevron.
struct OpenNOWValuePill<MenuContent: View>: View {
    let value: String
    var accessibilityLabel: String
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.openNowTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            menu()
        } label: {
            HStack(spacing: 8) {
                Text(value)
                    .font(OpenNOWFont.nunito(15, .black, relativeTo: .subheadline))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textMuted)
            }
            .foregroundStyle(theme.label)
            .padding(.horizontal, 16)
            .frame(minWidth: 44, minHeight: OpenNOWSpacing.hitTarget)
            .background(theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
            .contentShape(Capsule())
            .openNowInteractive(Capsule())
        }
        .menuIndicator(.hidden)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(value)
    }
}

// MARK: - Choice tile

/// A large choice (§2), as desktop's DLSS tiles: at least 56 pt, radius 12, title in Nunito
/// ExtraBold 14 and a `caption` detail. Selected is `focus` with `focusText`, or `face` with
/// `faceText` in console mode. In console Settings each tile is a D-pad stop.
struct OpenNOWChoiceTile: View {
    let title: String
    var detail: String?
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode

    private var selectedInk: Color { shellMode == .console ? theme.faceText : theme.focusText }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                    if let detail {
                        Text(detail)
                            .font(.openNow.caption)
                            .opacity(isSelected ? 0.86 : 1)
                            .foregroundStyle(isSelected ? selectedInk : theme.textMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(isSelected ? selectedInk : theme.label)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(ChoiceTileStyle(isSelected: isSelected))
        .consoleSettingsItem(radius: OpenNOWRadius.tile, onActivate: action)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The tile's surface, shared with tiles that draw their own content (`OpenNOWThemePackTile`).
    struct ChoiceTileStyle: ButtonStyle {
        let isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            ChoiceTileBody(configuration: configuration, isSelected: isSelected)
        }
    }

    fileprivate struct ChoiceTileBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool

        @Environment(\.openNowTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.openNowShellMode) private var shellMode

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
            configuration.label
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .background(isSelected ? (shellMode == .console ? theme.face : theme.focus) : theme.raised, in: shape)
                .overlay {
                    if !isSelected { shape.strokeBorder(theme.seamSoft, lineWidth: 1) }
                }
                .contentShape(shape)
                .openNowInteractive(shape, isPressed: configuration.isPressed, showsHover: !isSelected)
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}
