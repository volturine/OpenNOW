import SwiftUI

// MARK: - Model

/// Console Settings' state, kept by the shell (§5.6, `SettingsScreen.qml`): the selected section,
/// the choice or confirmation side sheet, a subpage shown in the rows pane, and where focus goes
/// between the two panes.
///
/// The selected section is the same value touch Settings shows (`MainTabView` hands it to both),
/// so switching modes from Settings keeps the page.
@MainActor
final class ConsoleSettingsModel: ObservableObject {
    static let sectionsGroup = "settings.sections"
    static let rowsGroup = "settings.rows"
    static let sectionPrefix = "settings.section."
    nonisolated static let rowPrefix = "settings.row."
    /// The rows pane's Back item while a subpage shows.
    static let backFocusID = "settings.row.back"
    static let confirmCancelFocusID = "settings.confirm.cancel"
    static let confirmActionFocusID = "settings.confirm.action"
    static let confirmSecondaryActionFocusID = "settings.confirm.secondary"

    /// The sections pane, in the touch landing's order: Account (its card there), then the
    /// landing's categories (§5.6).
    static let sections: [SettingsCategory] = [.account] + SettingsCategory.landing

    static func sectionID(_ category: SettingsCategory) -> String { sectionPrefix + category.rawValue }

    static func choiceFocusID(_ index: Int) -> String { "settings.choice.\(index)" }

    /// A focus id for a row or another stop in the rows pane.
    nonisolated static func newRowID() -> String { rowPrefix + UUID().uuidString }

    /// Each section's coloured 32 pt square (`SettingsScreen.qml:35-43`): Account `violet`,
    /// Stream `focus`, Input `mint`, Interface `face`, General `yellow`, Advanced `#252A35`,
    /// About `raisedStrong`.
    static func tint(_ category: SettingsCategory) -> OpenNOWIconTint {
        switch category {
        case .account: return .violet
        case .stream: return .focus
        case .input: return .mint
        case .interface: return .face
        case .general: return .yellow
        case .advanced: return .advanced
        case .about: return .neutral
        }
    }

    static func section(of id: String) -> SettingsCategory? {
        guard id.hasPrefix(sectionPrefix) else { return nil }
        return SettingsCategory(rawValue: String(id.dropFirst(sectionPrefix.count)))
    }

    static func isRow(_ id: String) -> Bool { id.hasPrefix(rowPrefix) }

    /// The next enabled option `delta` steps from `selection`, stopping at the ends as desktop's
    /// `stepRow` does; nil when there is none that way.
    static func step<Value: Hashable>(_ selection: Value, in options: [OpenNOWOption<Value>], by delta: Int) -> Value? {
        OpenNOWStepper<Value>.neighbour(of: selection, in: options, direction: delta)?.value
    }

    /// A list of options in the side sheet (`ConsoleChoiceSheet.qml`).
    struct Choice {
        struct Option {
            let label: String
            let isEnabled: Bool
        }

        let title: String
        let options: [Option]
        let current: Int?
        let choose: (Int) -> Void
    }

    /// A question before an action (`ConsoleWarningSheet.qml`): the touch confirmation's words.
    struct Confirmation {
        let title: String
        var message: String?
        let actionTitle: String
        var isDestructive = true
        let action: () -> Void
        /// A second way to go ahead, listed after the first (Reset Settings' "and per-game").
        var secondaryActionTitle: String? = nil
        var secondaryAction: (() -> Void)? = nil
    }

    enum Sheet {
        case choice(Choice)
        case confirm(Confirmation)
    }

    /// A page a row opens (Stats Metrics, Decoders…), shown in the rows pane as its touch page.
    struct Subpage {
        let title: String
        let content: AnyView
    }

    @Published var category: SettingsCategory = .stream
    @Published private(set) var sheet: Sheet?
    @Published private(set) var subpage: Subpage?
    /// A system sheet Settings put up (Report a Problem, Add Account, an export) has the screen;
    /// the controller does nothing underneath it.
    @Published var holdsControllerInput = false

    /// The row focus left for the sections pane, which it returns to.
    private var rowsReturnID: String?
    /// The row that opened the subpage.
    private var subpageReturnID: String?

    // MARK: Focus

    /// Whether focus is on the rows pane, where B goes to the sections.
    func rowsFocused(navigator: ConsoleFocusNavigator) -> Bool {
        navigator.region == .page && navigator.focusedID.map(Self.isRow) == true
    }

    /// Shows a section's rows. Choosing a section leaves any subpage.
    func select(_ category: SettingsCategory) {
        guard category != self.category else { return }
        self.category = category
        subpage = nil
        rowsReturnID = nil
    }

    /// The D-pad on the page (`SettingsScreen.qml:736-873`). In the sections pane, up and down
    /// choose the section as they go and right (or A) goes to the rows. In the rows pane, left and
    /// right adjust a value that takes them; otherwise left goes back to the sections. Returns
    /// whether it handled the press; the navigator takes the rest (down to the nav pill).
    func move(_ direction: ConsoleDirection, navigator: ConsoleFocusNavigator) -> Bool {
        guard navigator.region == .page, let id = navigator.focusedID else { return false }
        if let section = Self.section(of: id) {
            switch direction {
            case .up, .down:
                let sections = Self.sections
                guard let index = sections.firstIndex(of: section) else { return false }
                let next = index + (direction == .down ? 1 : -1)
                // Down past the last section is the navigator's: the nav pill.
                guard sections.indices.contains(next) else { return direction == .up }
                select(sections[next])
                navigator.requestFocus(Self.sectionID(sections[next]))
            case .right:
                enterRows(navigator: navigator)
            case .left:
                break
            }
            return true
        }
        guard Self.isRow(id) else { return false }
        if direction == .left || direction == .right, navigator.adjust(direction == .left ? -1 : 1) {
            return true
        }
        if !navigator.move(direction), direction == .left {
            focusSections(navigator: navigator)
        }
        return true
    }

    /// A on a section, or right: focus goes to the row it left, or the first.
    func enterRows(navigator: ConsoleFocusNavigator) {
        navigator.focus(inGroup: Self.rowsGroup, preferring: rowsReturnID)
    }

    /// Focus goes to the selected section, remembering the row it left.
    func focusSections(navigator: ConsoleFocusNavigator) {
        if let id = navigator.focusedID, Self.isRow(id) { rowsReturnID = id }
        navigator.requestFocus(Self.sectionID(category))
    }

    /// B on the page: a subpage goes back to its rows, the rows go to the sections. Returns false
    /// from the sections, where B leaves Settings.
    func back(navigator: ConsoleFocusNavigator) -> Bool {
        if subpage != nil {
            closeSubpage(navigator: navigator)
            return true
        }
        if rowsFocused(navigator: navigator) {
            focusSections(navigator: navigator)
            return true
        }
        return false
    }

    /// The page's hints (`SettingsScreen.qml:893-894`): B Sections while the rows have focus,
    /// B Back otherwise, and A Select.
    func hints(navigator: ConsoleFocusNavigator) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        let back = subpage == nil && rowsFocused(navigator: navigator) ? "Sections" : "Back"
        return ([OpenNOWHint(.b, back)], [OpenNOWHint(.a, "Select")])
    }

    // MARK: Sheets

    /// Opens every option of a row in the side sheet, focused on the current one.
    func presentChoice<Value: Hashable>(title: String, selection: Binding<Value>, options: [OpenNOWOption<Value>]) {
        let current = options.firstIndex { $0.value == selection.wrappedValue }
        sheet = .choice(Choice(title: title,
                               options: options.map { Choice.Option(label: $0.label, isEnabled: $0.isEnabled) },
                               current: current,
                               choose: { selection.wrappedValue = options[$0].value }))
    }

    /// A on an option: chooses it and closes the sheet, focus back on the row.
    func choose(_ index: Int) {
        guard case .choice(let choice) = sheet, choice.options.indices.contains(index),
              choice.options[index].isEnabled else { return }
        choice.choose(index)
        sheet = nil
    }

    func presentConfirmation(_ confirmation: Confirmation) {
        sheet = .confirm(confirmation)
    }

    /// The confirmation's action, then the sheet closes.
    func confirm(secondary: Bool = false) {
        guard case .confirm(let confirmation) = sheet else { return }
        sheet = nil
        if secondary { confirmation.secondaryAction?() } else { confirmation.action() }
    }

    func closeSheet() {
        sheet = nil
    }

    /// Where the sheet's focus starts: the current option, or Cancel.
    var sheetFocusID: String? {
        switch sheet {
        case .choice(let choice): return Self.choiceFocusID(choice.current ?? 0)
        case .confirm: return Self.confirmCancelFocusID
        case nil: return nil
        }
    }

    // MARK: Subpages

    func openSubpage(title: String, navigator: ConsoleFocusNavigator, content: () -> AnyView) {
        subpageReturnID = navigator.focusedID.flatMap { Self.isRow($0) ? $0 : nil }
        subpage = Subpage(title: title, content: content())
        navigator.requestFocus(Self.backFocusID)
    }

    func closeSubpage(navigator: ConsoleFocusNavigator) {
        guard subpage != nil else { return }
        subpage = nil
        if let id = subpageReturnID {
            navigator.requestFocus(id)
        } else {
            navigator.requestGroupFocus(Self.rowsGroup)
        }
        subpageReturnID = nil
    }

    /// Leaving the page closes its sheet and subpage, as desktop's screens do.
    func leave() {
        sheet = nil
        subpage = nil
        holdsControllerInput = false
    }
}

// MARK: - Page

/// Console Settings (§5.6, `SettingsScreen.qml`): a sections pane with coloured 32 pt squares, in
/// the touch landing's order, and a rows pane with the section's pages, built by the same page
/// builders as touch Settings (`SettingsView(consoleCategory:)`) with console row, segmented and
/// switch styles. Every row is a D-pad stop; values are written through the same bindings as a
/// touch, so they are the same values.
struct ConsoleSettingsView: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var model: ConsoleSettingsModel

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowsEndID = "settings.rows.end"

    var body: some View {
        HStack(alignment: .top, spacing: metrics.isPad ? 17 : 12) {
            sectionsPane
                .frame(width: metrics.isPad ? 252 : 180)
            rowsPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The rows open focused, as desktop's do; B goes to the sections.
        .onAppear { navigator.requestGroupFocus(ConsoleSettingsModel.rowsGroup) }
    }

    private var panelRadius: CGFloat { metrics.isPad ? 28 : 20 }

    // MARK: Sections

    private var sectionsPane: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    ForEach(ConsoleSettingsModel.sections) { category in
                        ConsoleSettingsSectionItem(category: category, isSelected: category == model.category,
                                                   focus: navigator.focus(of: ConsoleSettingsModel.sectionID(category))) {
                            model.select(category)
                            navigator.requestFocus(ConsoleSettingsModel.sectionID(category))
                        } onActivate: {
                            model.enterRows(navigator: navigator)
                        }
                    }
                }
                .padding(metrics.isPad ? 16 : 10)
            }
            .scrollIndicators(.hidden)
            .consoleScrollFollowsFocus(navigator, region: .page, scroller: scroller)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .openNowGlass(radius: panelRadius, strong: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    // MARK: Rows

    private var rowsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ZStack(alignment: .top) {
                rows
                    .opacity(model.subpage == nil ? 1 : 0)
                    .allowsHitTesting(model.subpage == nil)
                    .accessibilityHidden(model.subpage != nil)
                    // Rows scrolled up fade under the heading rather than stop at a hard edge.
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [theme.glassStrong, theme.glassStrong.opacity(0)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 14)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                if let subpage = model.subpage {
                    // The page's touch layout: it has no console one. B or Back returns.
                    NavigationStack {
                        subpage.content
                    }
                    .environment(\.openNowShellMode, .touch)
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .openNowGlass(radius: panelRadius, strong: true)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            if model.subpage != nil {
                ConsoleSettingsBackItem(title: model.category.title,
                                        focus: navigator.focus(of: ConsoleSettingsModel.backFocusID)) {
                    model.closeSubpage(navigator: navigator)
                }
            }
            if model.subpage == nil {
                // A subpage names itself in its own bar.
                Text(model.category.title)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 22 : 18, .black, relativeTo: .title2))
                    .tracking(-0.2)
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            if model.subpage == nil, let meta {
                Text(meta)
                    .openNowOverline(metrics.isPad ? 12 : 11)
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(.horizontal, ConsoleSettingsRowMetrics.column(metrics))
        .padding(.top, metrics.isPad ? 20 : 12)
        .padding(.bottom, metrics.isPad ? 8 : 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The right of the heading (`SettingsScreen.qml` `sectionMeta`): the membership on Account.
    private var meta: String? {
        model.category == .account ? OpenNOWProfileSummary(store: store).tier : nil
    }

    private var rows: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsView(consoleCategory: model.category)
                        // Fresh per section, so its rows open at the top.
                        .id(model.category)
                    Color.clear.frame(height: 1).id(Self.rowsEndID)
                }
                .padding(.horizontal, ConsoleSettingsRowMetrics.column(metrics))
                .padding(.bottom, metrics.isPad ? 16 : 10)
            }
            .scrollIndicators(.hidden)
            .onChangeCompat(of: navigator.focusedID) { id in
                guard let id, navigator.region == .page, ConsoleSettingsModel.isRow(id) else { return }
                // The last stop brings the rest of the page with it, so the rows after it (About's
                // thanks, say) are seen too.
                let isLast = navigator.reachableIDs(inGroup: ConsoleSettingsModel.rowsGroup).last == id
                withAnimation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion)) {
                    if isLast {
                        scroller.scrollTo(Self.rowsEndID, anchor: .bottom)
                    } else {
                        scroller.scrollTo(id)
                    }
                }
            }
        }
        .environment(\.consoleSettings, ConsoleSettingsContext(navigator: navigator, model: model,
                                                               isActive: model.subpage == nil))
        .environment(\.openNowSettingsCategory, $model.category)
    }
}

/// A section in the sections pane (`SettingsScreen.qml:752-806`): the coloured square and the name
/// on a 40 pt capsule, `face` with `faceText` when selected; focus adds a 3 pt `face` border and
/// the `focus` halo. A touch selects it; A (or right) goes to its rows.
private struct ConsoleSettingsSectionItem: View {
    let category: SettingsCategory
    let isSelected: Bool
    let focus: OpenNOWConsoleFocus
    let onSelect: () -> Void
    let onActivate: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        let focused = focus == .focused
        Button(action: onSelect) {
            HStack(spacing: 10) {
                OpenNOWIconSquare(systemImage: category.symbolName, isSelected: isSelected,
                                  tint: ConsoleSettingsModel.tint(category))
                Text(category.title)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .black, relativeTo: .body))
                    .foregroundStyle(isSelected ? theme.faceText : theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .frame(minHeight: metrics.isPad ? 41 : 40)
            .background {
                if isSelected { Capsule().fill(theme.face) }
            }
            .overlay {
                if focused && !isSelected { Capsule().strokeBorder(theme.face, lineWidth: 3) }
            }
            .overlay {
                if focused {
                    Capsule().strokeBorder(theme.focus.opacity(0.5), lineWidth: 5).padding(-5)
                }
            }
            .frame(minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        // Navigation chrome, as the nav pill: capped, with the large content viewer beyond.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .consoleFocusable(id: ConsoleSettingsModel.sectionID(category), group: ConsoleSettingsModel.sectionsGroup,
                          onActivate: onActivate)
        .accessibilityLabel(category.title)
        .accessibilityHint(category.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The rows pane's Back item while a subpage shows: "‹ <Section>".
private struct ConsoleSettingsBackItem: View {
    let title: String
    let focus: OpenNOWConsoleFocus
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        let focused = focus == .focused
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                Text(title)
                    .font(OpenNOWFont.nunito(14, .black, relativeTo: .subheadline))
                    .lineLimit(1)
            }
            .foregroundStyle(focused ? theme.faceText : theme.label)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(focused ? theme.face : theme.raised, in: Capsule())
            .overlay {
                if !focused { Capsule().strokeBorder(theme.face.opacity(0.18), lineWidth: 1) }
            }
            .openNowFocusFrame(radius: 18, focus: focus, showsIdleBorder: false)
            .frame(minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .consoleFocusable(id: ConsoleSettingsModel.backFocusID, group: ConsoleSettingsModel.rowsGroup,
                          onActivate: action)
        .accessibilityLabel("Back to \(title)")
    }
}

// MARK: - Sheet

/// Console Settings' side sheet: a row's options (`ConsoleChoiceSheet.qml`), the section as the
/// eyebrow and the row as the title, the current option marked; or a confirmation
/// (`ConsoleWarningSheet.qml`) with Cancel first. A chooses, B cancels.
struct ConsoleSettingsSheet: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var model: ConsoleSettingsModel

    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.isPad ? 18 : 12) {
            switch model.sheet {
            case .choice(let choice):
                OpenNOWSideSheetHeader(eyebrow: model.category.title.uppercased(), title: choice.title)
                VStack(spacing: 2) {
                    ForEach(Array(choice.options.enumerated()), id: \.offset) { index, option in
                        let id = ConsoleSettingsModel.choiceFocusID(index)
                        let isCurrent = index == choice.current
                        OpenNOWListRow(title: option.label, summary: option.isEnabled ? nil : "Unavailable",
                                       accessory: isCurrent ? .value("Current") : .none, isSelected: isCurrent,
                                       consoleFocus: navigator.focus(of: id)) {
                            model.choose(index)
                        }
                        .disabled(!option.isEnabled)
                        .consoleFocusable(id: id, region: .sheet, enabled: option.isEnabled) { model.choose(index) }
                    }
                }
            case .confirm(let confirmation):
                OpenNOWSideSheetHeader(eyebrow: model.category.title.uppercased(), title: confirmation.title,
                                       subtitle: confirmation.message)
                VStack(spacing: 2) {
                    row(ConsoleSettingsModel.confirmCancelFocusID, "Cancel", systemImage: "xmark") {
                        model.closeSheet()
                    }
                    row(ConsoleSettingsModel.confirmActionFocusID, confirmation.actionTitle,
                        systemImage: confirmation.isDestructive ? "exclamationmark.triangle" : "checkmark") {
                        model.confirm()
                    }
                    if let secondaryTitle = confirmation.secondaryActionTitle {
                        row(ConsoleSettingsModel.confirmSecondaryActionFocusID, secondaryTitle,
                            systemImage: confirmation.isDestructive ? "exclamationmark.triangle" : "checkmark") {
                            model.confirm(secondary: true)
                        }
                    }
                }
            case nil:
                EmptyView()
            }
        }
        .onAppear(perform: focusStart)
        .onChangeCompat(of: model.sheetFocusID) { _ in focusStart() }
    }

    private func focusStart() {
        if let id = model.sheetFocusID { navigator.requestSheetFocus(id) }
    }

    private func row(_ id: String, _ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        OpenNOWListRow(title: title, systemImage: systemImage, accessory: .none, iconTint: .neutral,
                       consoleFocus: navigator.focus(of: id), action: action)
            .consoleFocusable(id: id, region: .sheet, onActivate: action)
    }
}

// MARK: - Shared section

private struct OpenNOWSettingsCategoryKey: EnvironmentKey {
    static let defaultValue: Binding<SettingsCategory>? = nil
}

extension EnvironmentValues {
    /// The Settings section both modes show (`MainTabView`), so switching modes from Settings
    /// keeps the page. Nil leaves touch Settings its own.
    var openNowSettingsCategory: Binding<SettingsCategory>? {
        get { self[OpenNOWSettingsCategoryKey.self] }
        set { self[OpenNOWSettingsCategoryKey.self] = newValue }
    }
}
