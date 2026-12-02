import SwiftUI

// MARK: - Context

/// What a console Settings row needs from the page around it (§5.6): the focus navigator, and the
/// page model that opens the choice and confirmation sheets and subpages. Nil everywhere else, so
/// the same page builders and controls draw as touch Settings does outside console Settings.
struct ConsoleSettingsContext {
    let navigator: ConsoleFocusNavigator
    let model: ConsoleSettingsModel
    /// False while a subpage covers the rows. They stay laid out, so their ids (and the row focus
    /// returns to) survive, but they are no focus stops.
    var isActive = true
}

private struct ConsoleSettingsContextKey: EnvironmentKey {
    static let defaultValue: ConsoleSettingsContext? = nil
}

private struct ConsoleSettingsSlotKey: EnvironmentKey {
    static let defaultValue: ConsoleSettingsControlSlot? = nil
}

extension EnvironmentValues {
    /// Set by console Settings on its rows pane; nil elsewhere.
    var consoleSettings: ConsoleSettingsContext? {
        get { self[ConsoleSettingsContextKey.self] }
        set { self[ConsoleSettingsContextKey.self] = newValue }
    }

    /// The `LabeledContent` row a control sits in, which takes its actions (see
    /// `consoleSettingsControl(activate:adjust:)`).
    fileprivate(set) var consoleSettingsSlot: ConsoleSettingsControlSlot? {
        get { self[ConsoleSettingsSlotKey.self] }
        set { self[ConsoleSettingsSlotKey.self] = newValue }
    }
}

// MARK: - Row

/// A console settings row (`SettingRow.qml`): the content inside the row padding, a 1 pt `face`
/// 9 % divider at rest, and when it has focus `face` 10 % with the focus frame (8 % with the
/// parked frame while a sheet is over it). A row with `onActivate` is a stop for the D-pad in the
/// rows pane: A calls it, and Left and Right call `onAdjust` when the row adjusts a value. A row
/// without one is information, which the D-pad passes, as desktop's info rows. Outside console
/// Settings it is just its content.
struct ConsoleSettingsRow<Content: View>: View {
    var enabled = true
    var onActivate: (() -> Void)?
    var onAdjust: ((Int) -> Void)?
    @ViewBuilder let content: (OpenNOWConsoleFocus) -> Content

    @Environment(\.consoleSettings) private var context
    @State private var id = ConsoleSettingsModel.newRowID()

    var body: some View {
        if let context {
            let isStop = onActivate != nil
            ConsoleSettingsRowChrome(navigator: context.navigator, id: id, isStop: isStop, content: content)
                .consoleFocusable(id: id, group: ConsoleSettingsModel.rowsGroup,
                                  enabled: context.isActive && enabled && isStop,
                                  onActivate: { onActivate?() }, onAdjust: onAdjust)
        } else {
            content(.idle)
        }
    }
}

private struct ConsoleSettingsRowChrome<Content: View>: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    let id: String
    let isStop: Bool
    let content: (OpenNOWConsoleFocus) -> Content

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        let focus = isStop ? navigator.focus(of: id) : .idle
        let radius: CGFloat = metrics.isPad ? 17 : 12
        let inset = ConsoleSettingsRowMetrics.inset(metrics)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content(focus)
            .padding(.horizontal, inset)
            .padding(.vertical, metrics.isPad ? 9 : 6)
            .frame(maxWidth: .infinity, minHeight: metrics.rowMinHeight, alignment: .leading)
            .background(focus == .focused ? theme.face.opacity(0.10)
                        : focus == .parked ? theme.face.opacity(0.08) : Color.clear, in: shape)
            .overlay(alignment: .bottom) {
                if focus == .idle {
                    theme.face.opacity(0.09)
                        .frame(height: 1)
                        .padding(.horizontal, metrics.isPad ? 13 : 9)
                        .accessibilityHidden(true)
                }
            }
            .openNowFocusFrame(radius: radius, focus: focus, showsIdleBorder: false)
            .contentShape(shape)
            // A touch puts console focus where it landed, as the other console pages do.
            .simultaneousGesture(TapGesture().onEnded {
                if isStop { navigator.requestFocus(id) }
            })
            // The highlight reaches past the text column, so a row's title lines up with the
            // section headers, footers and notes between the rows.
            .padding(.horizontal, -inset)
    }
}

/// The rows pane's insets.
enum ConsoleSettingsRowMetrics {
    /// From a row's edge to its text (`SettingRow.qml` 25 px).
    static func inset(_ metrics: ConsoleMetrics) -> CGFloat { metrics.isPad ? 17 : 12 }

    /// From the rows pane's edge to the text column: the row inset and room for the focus halo.
    static func column(_ metrics: ConsoleMetrics) -> CGFloat { inset(metrics) + 7 }
}

/// A row's title (and description) in console type: Nunito Black for the title, as
/// `SettingRow.qml` draws it.
private struct ConsoleSettingsTitle: ViewModifier {
    var muted = false
    var tint: Color?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    func body(content: Content) -> some View {
        content
            .font(OpenNOWFont.nunito(metrics.isPad ? 15 : 14, .black, relativeTo: .body))
            .foregroundStyle(tint ?? (muted ? theme.textMuted : theme.label))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    fileprivate func consoleSettingsTitle(muted: Bool = false, tint: Color? = nil) -> some View {
        modifier(ConsoleSettingsTitle(muted: muted, tint: tint))
    }
}

// MARK: - Styles

extension View {
    /// The console Settings rows pane's styles (§5.6): switches, `LabeledContent` rows, pickers,
    /// buttons and links each draw as a console row that the D-pad reaches.
    func consoleSettingsRowStyles() -> some View {
        toggleStyle(ConsoleSettingsToggleStyle())
            .labeledContentStyle(ConsoleSettingsRowStyle())
            .buttonStyle(ConsoleSettingsButtonStyle())
            .labelStyle(ConsoleSettingsLabelStyle())
    }
}

/// A switch row (`SettingRow.qml` toggle): the label, then the console switch. A toggles it.
struct ConsoleSettingsToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToggleRow(configuration: configuration)
    }

    private struct ToggleRow: View {
        let configuration: ToggleStyleConfiguration

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            ConsoleSettingsRow(enabled: isEnabled, onActivate: { configuration.isOn.toggle() }) { _ in
                HStack(spacing: 16) {
                    configuration.label
                        .consoleSettingsTitle()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(isEnabled ? 1 : 0.45)
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                        .toggleStyle(.openNowSwitchOnly)
                        .fixedSize()
                }
                .contentShape(Rectangle())
                .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
            }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }
    }
}

/// A button or link row: the label, then a `›` capsule (desktop's action value pill). Destructive
/// buttons draw their title in `coral`. `inline` is a capsule of its own inside a row (Connect,
/// Switch), focused on its own.
struct ConsoleSettingsButtonStyle: PrimitiveButtonStyle {
    var inline = false

    func makeBody(configuration: Configuration) -> some View {
        if inline {
            InlineButton(configuration: configuration)
        } else {
            ButtonRow(configuration: configuration)
        }
    }

    private struct ButtonRow: View {
        let configuration: PrimitiveButtonStyleConfiguration

        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.openNowTheme) private var theme
        @Environment(\.openNowConsoleMetrics) private var metrics

        var body: some View {
            ConsoleSettingsRow(enabled: isEnabled, onActivate: { configuration.trigger() }) { focus in
                HStack(spacing: 16) {
                    configuration.label
                        // A label that is a `LabeledContent` (Stats › Metrics) reads as one line.
                        .labeledContentStyle(.automatic)
                        .consoleSettingsTitle(tint: configuration.role == .destructive ? theme.coral : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.system(size: metrics.isPad ? 13 : 12, weight: .bold))
                        .foregroundStyle(focus == .focused ? theme.faceText : theme.label)
                        .frame(width: 44, height: metrics.isPad ? 34 : 30)
                        .background(focus == .focused ? theme.face : theme.raised, in: Capsule())
                        .overlay {
                            if focus != .focused { Capsule().strokeBorder(theme.face.opacity(0.18), lineWidth: 1) }
                        }
                        .accessibilityHidden(true)
                }
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onTapGesture { if isEnabled { configuration.trigger() } }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if isEnabled { configuration.trigger() } }
        }
    }

    private struct InlineButton: View {
        let configuration: PrimitiveButtonStyleConfiguration

        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.openNowTheme) private var theme

        var body: some View {
            configuration.label
                .font(OpenNOWFont.nunito(14, .black, relativeTo: .subheadline))
                .foregroundStyle(configuration.role == .destructive ? theme.coral : theme.label)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(theme.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.face.opacity(0.18), lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.45)
                .consoleSettingsItem(radius: 18) { if isEnabled { configuration.trigger() } }
                .frame(minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
                .onTapGesture { if isEnabled { configuration.trigger() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if isEnabled { configuration.trigger() } }
        }
    }
}

/// Labels in the rows pane: a muted 16 pt symbol, then the title.
struct ConsoleSettingsLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabelBody(configuration: configuration)
    }

    private struct LabelBody: View {
        let configuration: LabelStyleConfiguration

        @Environment(\.openNowTheme) private var theme

        var body: some View {
            HStack(spacing: 12) {
                configuration.icon
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                configuration.title
            }
        }
    }
}

/// A `LabeledContent` row (`SettingRow.qml`): the label, and the value or control beside it, under
/// it when they do not fit or at accessibility sizes. A control inside (a segmented control, a
/// stepper, a slider, a value menu) hands the row its actions through
/// `consoleSettingsControl(activate:adjust:)`; a row with none is information.
struct ConsoleSettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: LabeledContentStyleConfiguration

        @StateObject private var slot = ConsoleSettingsControlSlot()
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.openNowTheme) private var theme

        var body: some View {
            ConsoleSettingsRow(enabled: isEnabled,
                               onActivate: slot.isInteractive ? { [slot] in slot.activate?() } : nil,
                               onAdjust: slot.isAdjustable ? { [slot] in slot.adjust?($0) } : nil) { _ in
                if dynamicTypeSize.isAccessibilitySize {
                    stacked
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            label.frame(maxWidth: .infinity, alignment: .leading)
                            content.fixedSize()
                        }
                        stacked
                    }
                }
            }
        }

        private var stacked: some View {
            VStack(alignment: .leading, spacing: 10) {
                label
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        private var label: some View {
            configuration.label.consoleSettingsTitle(muted: !slot.isInteractive)
        }

        private var content: some View {
            configuration.content
                .font(OpenNOWFont.nunito(15, .extraBold, relativeTo: .body))
                .foregroundStyle(theme.textMuted)
                // The controls inside keep their own look; buttons there are parts of a control.
                .buttonStyle(.automatic)
                .environment(\.consoleSettingsSlot, slot)
        }
    }
}

// MARK: - Controls

/// The actions a control gives the `LabeledContent` row it sits in.
@MainActor
final class ConsoleSettingsControlSlot: ObservableObject {
    @Published private(set) var isInteractive = false
    @Published private(set) var isAdjustable = false
    var activate: (() -> Void)?
    var adjust: ((Int) -> Void)?

    func attach(adjustable: Bool) {
        if !isInteractive { isInteractive = true }
        if isAdjustable != adjustable { isAdjustable = adjustable }
    }

    func detach() {
        if isInteractive { isInteractive = false }
        if isAdjustable { isAdjustable = false }
    }
}

private struct ConsoleSettingsControl: ViewModifier {
    let activate: (() -> Void)?
    let adjust: ((Int) -> Void)?

    @Environment(\.consoleSettingsSlot) private var slot

    func body(content: Content) -> some View {
        // Kept current on every redraw: the options behind a control change with the plan and
        // the aspect ratio.
        slot?.activate = activate
        slot?.adjust = adjust
        return content
            .onAppear { slot?.attach(adjustable: adjust != nil) }
            .onDisappear { slot?.detach() }
    }
}

private struct ConsoleSettingsOptions<Value: Hashable>: ViewModifier {
    let title: String
    @Binding var selection: Value
    let options: [OpenNOWOption<Value>]

    @Environment(\.consoleSettings) private var context

    func body(content: Content) -> some View {
        let selection = $selection
        let activate: (() -> Void)?
        if let model = context?.model {
            activate = { [title, options] in model.presentChoice(title: title, selection: selection, options: options) }
        } else {
            activate = nil
        }
        return content.consoleSettingsControl(activate: activate, adjust: { [options] delta in
            if let next = ConsoleSettingsModel.step(selection.wrappedValue, in: options, by: delta) {
                selection.wrappedValue = next
            }
        })
    }
}

extension View {
    /// In a console Settings `LabeledContent` row, A on the row calls `activate` and Left and
    /// Right call `adjust` (when given). Does nothing anywhere else.
    func consoleSettingsControl(activate: (() -> Void)?, adjust: ((Int) -> Void)?) -> some View {
        modifier(ConsoleSettingsControl(activate: activate, adjust: adjust))
    }

    /// A value chosen from `options`: in a console Settings row, Left and Right step through the
    /// enabled options (stopping at the ends) and A opens them all in a side sheet titled
    /// `title`. Writes the same `selection` a touch does.
    func consoleSettingsOptions<Value: Hashable>(title: String, selection: Binding<Value>,
                                                 options: [OpenNOWOption<Value>]) -> some View {
        modifier(ConsoleSettingsOptions(title: title, selection: selection, options: options))
    }
}

/// A focus stop of its own inside a row (a preset tile, an accent swatch, an inline button):
/// the focus frame drawn at `radius`, A calls `onActivate`. Does nothing outside console Settings.
private struct ConsoleSettingsItem: ViewModifier {
    let radius: CGFloat
    let onActivate: () -> Void

    @Environment(\.consoleSettings) private var context
    @Environment(\.isEnabled) private var isEnabled
    @State private var id = ConsoleSettingsModel.newRowID()

    func body(content: Content) -> some View {
        if let context {
            ConsoleSettingsItemFrame(navigator: context.navigator, id: id, radius: radius, content: content)
                .consoleFocusable(id: id, group: ConsoleSettingsModel.rowsGroup,
                                  enabled: context.isActive && isEnabled, onActivate: onActivate)
        } else {
            content
        }
    }
}

private struct ConsoleSettingsItemFrame<Content: View>: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    let id: String
    let radius: CGFloat
    let content: Content

    var body: some View {
        content
            .openNowFocusFrame(radius: radius, focus: navigator.focus(of: id), showsIdleBorder: false)
            .simultaneousGesture(TapGesture().onEnded { navigator.requestFocus(id) })
    }
}

extension View {
    /// Makes this view a console Settings focus stop of its own (see `ConsoleSettingsItem`).
    func consoleSettingsItem(radius: CGFloat, onActivate: @escaping () -> Void) -> some View {
        modifier(ConsoleSettingsItem(radius: radius, onActivate: onActivate))
    }

    /// A text field row: in console Settings, A puts the cursor in the field.
    func consoleSettingsField(_ focus: FocusState<Bool>.Binding) -> some View {
        modifier(ConsoleSettingsField(focus: focus))
    }

    /// A small button inside a row (Connect, Switch): `.bordered` (or `.borderedProminent`) in
    /// touch Settings, and a console capsule that the D-pad reaches in console Settings.
    func settingsInlineButton(prominent: Bool = false) -> some View {
        modifier(SettingsInlineButton(prominent: prominent))
    }
}

private struct SettingsWideControlRow: ViewModifier {
    @Environment(\.consoleSettings) private var context

    func body(content: Content) -> some View {
        if context != nil {
            content.labeledContentStyle(ConsoleSettingsRowStyle())
        } else {
            content.labeledContentStyle(OpenNOWSettingsRowStyle(inForm: true, stacksOnCompact: true))
        }
    }
}

extension View {
    /// A row whose control wants the width (a slider): stacked under its label on compact touch
    /// Settings; a console row in console Settings.
    func settingsWideControlRow() -> some View {
        modifier(SettingsWideControlRow())
    }
}

private struct ConsoleSettingsField: ViewModifier {
    let focus: FocusState<Bool>.Binding

    @Environment(\.consoleSettings) private var context
    @Environment(\.openNowTheme) private var theme

    func body(content: Content) -> some View {
        if context != nil {
            ConsoleSettingsRow(onActivate: { focus.wrappedValue = true }) { _ in
                content
                    .font(OpenNOWFont.nunito(15, .bold, relativeTo: .body))
                    .foregroundStyle(theme.label)
                    .padding(.horizontal, 14)
                    .frame(minHeight: OpenNOWSpacing.hitTarget)
                    .background(theme.controlTrack, in: RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous)
                        .strokeBorder(theme.seam, lineWidth: 1))
            }
        } else {
            content
        }
    }
}

private struct SettingsInlineButton: ViewModifier {
    let prominent: Bool

    @Environment(\.consoleSettings) private var context

    func body(content: Content) -> some View {
        if context != nil {
            content.buttonStyle(ConsoleSettingsButtonStyle(inline: true))
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

// MARK: - Picker

/// A settings choice from a list. Touch Settings draws it as a row (§2, step 4b): a short list
/// that does not change (five options at most) as an `OpenNOWSegmented` control under or beside
/// the label, and a longer or changing list as an `OpenNOWValuePill` that opens every option as a
/// menu. Console Settings draws `SettingRow.qml`'s rows: up to six options as a cycler (‹ value ›
/// with a dot per option) that Left and Right step through, more as a value pill. A opens every
/// option in a side sheet. Both write `selection`.
struct OpenNOWSettingsPicker<Value: Hashable>: View {
    /// How touch Settings shows the options.
    enum Presentation {
        /// Every option visible as a segment: for five options or fewer that do not change.
        case segmented
        /// The current value in a pill that opens every option as a menu.
        case menu
    }

    let title: String
    var description: String?
    @Binding var selection: Value
    let options: [OpenNOWOption<Value>]
    let presentation: Presentation

    @Environment(\.consoleSettings) private var context

    init(_ title: String, description: String? = nil, selection: Binding<Value>,
         options: [OpenNOWOption<Value>], presentation: Presentation) {
        self.title = title
        self.description = description
        _selection = selection
        self.options = options
        self.presentation = presentation
    }

    private var currentLabel: String { options.first { $0.value == selection }?.label ?? "—" }

    var body: some View {
        if let context {
            ConsoleSettingsPickerRow(title: title, description: description, selection: $selection,
                                     options: options, model: context.model)
        } else {
            LabeledContent {
                switch presentation {
                case .segmented:
                    OpenNOWSegmented(selection: $selection, options: options, accessibilityLabel: title)
                case .menu:
                    OpenNOWValuePill(value: currentLabel, accessibilityLabel: title) {
                        Picker(title, selection: $selection) {
                            ForEach(options) { option in
                                Text(option.label).tag(option.value)
                                    .disabled(!option.isEnabled)
                            }
                        }
                    }
                }
            } label: {
                OpenNOWSettingLabel(title, description: description)
            }
        }
    }
}

private struct ConsoleSettingsPickerRow<Value: Hashable>: View {
    let title: String
    let description: String?
    @Binding var selection: Value
    let options: [OpenNOWOption<Value>]
    let model: ConsoleSettingsModel

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Desktop cycles short lists in place (`SettingsScreen.qml` `settingsModel`).
    private var cycles: Bool { options.count <= 6 }
    private var currentLabel: String { options.first { $0.value == selection }?.label ?? "—" }

    var body: some View {
        ConsoleSettingsRow(enabled: isEnabled, onActivate: present, onAdjust: cycles ? step : nil) { focus in
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        titleText
                        value(focus: focus)
                    }
                } else {
                    HStack(spacing: 16) {
                        titleText.frame(maxWidth: .infinity, alignment: .leading)
                        value(focus: focus)
                    }
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onTapGesture { if isEnabled { present() } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(currentLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { present() }
        .accessibilityAdjustableAction { direction in
            guard cycles else { return }
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    @ViewBuilder
    private var titleText: some View {
        if let description {
            OpenNOWSettingLabel(title, description: description)
        } else {
            Text(title).consoleSettingsTitle()
        }
    }

    @ViewBuilder
    private func value(focus: OpenNOWConsoleFocus) -> some View {
        if cycles {
            HStack(spacing: 6) {
                chevron("chevron.left", focus: focus) { step(-1) }
                VStack(spacing: 4) {
                    Text(currentLabel)
                        .font(OpenNOWFont.nunito(15, .black, relativeTo: .body))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 4) {
                        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                            let current = option.value == selection
                            Capsule()
                                .fill(current ? theme.face : theme.face.opacity(0.3))
                                .frame(width: current ? 13 : 4, height: 4)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .frame(width: metrics.isPad ? 128 : 112)
                chevron("chevron.right", focus: focus) { step(1) }
            }
        } else {
            HStack(spacing: 8) {
                Text(currentLabel)
                    .font(OpenNOWFont.nunito(15, .black, relativeTo: .body))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(focus == .focused ? theme.faceText : theme.label)
            .padding(.horizontal, 16)
            .frame(minHeight: metrics.isPad ? 34 : 30)
            .background(focus == .focused ? theme.face : theme.raised, in: Capsule())
            .overlay {
                if focus != .focused { Capsule().strokeBorder(theme.face.opacity(0.18), lineWidth: 1) }
            }
        }
    }

    private func chevron(_ symbol: String, focus: OpenNOWConsoleFocus, action: @escaping () -> Void) -> some View {
        let focused = focus == .focused
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(focused ? theme.faceText : theme.label)
                .frame(width: 34, height: 34)
                .background(focused ? theme.face : Color.clear, in: Circle())
                .overlay {
                    if !focused { Circle().strokeBorder(theme.face.opacity(0.22), lineWidth: 1) }
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .accessibilityHidden(true)
    }

    private func present() {
        model.presentChoice(title: title, selection: $selection, options: options)
    }

    private func step(_ delta: Int) {
        if let next = ConsoleSettingsModel.step(selection, in: options, by: delta) { selection = next }
    }
}

// MARK: - Subpage link

/// A settings row that opens a page of its own (Controller Shortcuts, Stats Metrics, Decoders…).
/// Touch Settings pushes it with a `NavigationLink`; console Settings shows it in the rows pane
/// with a Back item, as its touch page, since it has no console layout.
struct SettingsSubpageLink<Destination: View, Label: View>: View {
    let title: String
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label

    @Environment(\.consoleSettings) private var context

    var body: some View {
        if let context {
            Button {
                context.model.openSubpage(title: title, navigator: context.navigator) { AnyView(destination()) }
            } label: {
                label()
            }
        } else {
            NavigationLink {
                destination()
            } label: {
                label()
            }
        }
    }
}
