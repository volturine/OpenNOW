import SwiftUI
import GameController
import Combine

// MARK: - Pages

/// The console shell's pages (§5.6). Home, Library, Store and Settings are the nav pill's primary
/// pages; Details is pushed over them and hides the pill, as on desktop.
enum ConsolePage: String, CaseIterable, Identifiable {
    case home
    case library
    case store
    case settings
    case details

    var id: String { rawValue }

    static let primary: [ConsolePage] = [.home, .library, .store, .settings]

    /// The centred top-bar title (`HomeScreen.qml:424` "My games", `LibraryScreen.qml:561`,
    /// `StoreScreen.qml:314`, `SettingsScreen.qml:891`; details has none).
    var title: String {
        switch self {
        case .home: return "My games"
        case .library: return "Library"
        case .store: return "Store"
        case .settings: return "Settings"
        case .details: return ""
        }
    }

    /// The pill's name for the page.
    var navTitle: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .store: return "Store"
        case .settings: return "Settings"
        case .details: return "Details"
        }
    }

    var glyph: OpenNOWGlyph? {
        switch self {
        case .home: return .home
        case .library: return .library
        case .store: return .store
        case .settings: return .settings
        case .details: return nil
        }
    }

    var showsNavPill: Bool { self != .details }

    /// The page's resting hints, from desktop's per-screen map (§5.5): Home with a tile focused,
    /// Library, Store, Details, and Settings with its rows focused.
    var defaultHints: (left: [OpenNOWHint], right: [OpenNOWHint]) {
        switch self {
        case .home: return ([OpenNOWHint(.y, "Search")], [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")])
        case .library: return ([OpenNOWHint(.view, "Search")], [OpenNOWHint(.y, "Pin to Home"), OpenNOWHint(.a, "Details")])
        case .store: return ([OpenNOWHint(.b, "Back")], [OpenNOWHint(.a, "Details")])
        case .details: return ([OpenNOWHint(.b, "Back")], [OpenNOWHint(.y, "Pin to Home"), OpenNOWHint(.a, "Play")])
        case .settings: return ([OpenNOWHint(.b, "Sections")], [OpenNOWHint(.a, "Select")])
        }
    }
}

// MARK: - Controller status

/// The controller console mode shows prompts for: whether one is connected, its glyphs and its
/// battery (`AppChrome.qml:24-28`). Tracks connections and the current controller; the battery is
/// read again each minute, as `GCDeviceBattery` posts no changes.
@MainActor
final class ConsoleControllerStatus: ObservableObject {
    @Published private(set) var isConnected = false
    /// 0–100, nil while the controller does not report one.
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var glyphs = ControllerGlyphSet.kenney

    private let preview: Bool
    private var observers: [NSObjectProtocol] = []
    private var batteryTimer: AnyCancellable?

    /// `preview` (`--opennow-controller-preview`) reports an Xbox controller with Kenney glyphs
    /// and a fixed battery reading, for screenshots without hardware.
    init(preview: Bool = false) {
        self.preview = preview
        if preview {
            isConnected = true
            batteryPercent = 82
            return
        }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.GCControllerDidConnect, .GCControllerDidDisconnect, .GCControllerDidBecomeCurrent]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        batteryTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The controller to describe: the current one when it is a gamepad, else the first gamepad.
    private var primaryController: GCController? {
        if let current = GCController.current, current.extendedGamepad != nil { return current }
        return GCController.controllers().first { $0.extendedGamepad != nil }
    }

    func refresh() {
        guard !preview else { return }
        let controller = primaryController
        isConnected = controller != nil
        batteryPercent = controller?.battery.flatMap(Self.percent(of:))
        glyphs = controller?.extendedGamepad.map(ControllerGlyphSet.init(gamepad:)) ?? .kenney
    }

    /// A reading only when the controller knows its state; an unknown state reports level 0.
    nonisolated static func percent(level: Float, state: GCDeviceBattery.State) -> Int? {
        guard state != .unknown else { return nil }
        return Int((min(max(level, 0), 1) * 100).rounded())
    }

    private static func percent(of battery: GCDeviceBattery) -> Int? {
        percent(level: battery.batteryLevel, state: battery.batteryState)
    }
}

// MARK: - Shell

/// Console mode's frame (§5.4, `AppChrome.qml`): the profile chip, the centred page title and
/// the status chip along the top; the hints and the nav pill along the bottom; the page between.
/// The status bar is hidden and every edge keeps the console margin or the safe area, whichever
/// is larger. Hints and the pill's LB/RB prompts show only while a controller is connected.
///
/// Pages are placeholders until their console layouts arrive (steps 3d–3g).
struct ConsoleShellView: View {
    @Binding var page: ConsolePage
    @ObservedObject var controllers: ConsoleControllerStatus
    /// The pill's "Touch mode" item.
    let onTouchMode: () -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme

    var body: some View {
        let metrics = ConsoleMetrics.current
        GeometryReader { proxy in
            let insets = metrics.insets(safeArea: proxy.safeAreaInsets)
            VStack(spacing: 0) {
                ConsoleTopBar(title: page.title,
                              battery: controllers.isConnected ? controllers.batteryPercent : nil)
                ConsolePlaceholderPage(page: $page, onTouchMode: onTouchMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, metrics.isPad ? 20 : 10)
                bottomBar(metrics: metrics)
            }
            .padding(insets)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .background { background }
        .environment(\.openNowShellMode, .console)
        .environment(\.openNowConsoleMetrics, metrics)
        .environment(\.openNowControllerGlyphs, controllers.glyphs)
        .statusBarHidden(true)
    }

    /// The page's hints, or none without a controller: prompts for buttons nobody can press are
    /// noise (§5.4).
    static func hints(for page: ConsolePage, controllerConnected: Bool) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        controllerConnected ? page.defaultHints : ([], [])
    }

    @ViewBuilder
    private func bottomBar(metrics: ConsoleMetrics) -> some View {
        let hints = Self.hints(for: page, controllerConnected: controllers.isConnected)
        OpenNOWHintBar(leftHints: hints.left, rightHints: hints.right) {
            if page.showsNavPill {
                OpenNOWConsoleNavPill(selection: page, showsShoulderGlyphs: controllers.isConnected,
                                      onSelect: { page = $0 }, onTouchMode: onTouchMode)
            } else {
                Color.clear.frame(width: 0, height: metrics.navPillHeight)
            }
        }
        .frame(minHeight: metrics.navPillHeight)
    }

    @ViewBuilder
    private var background: some View {
        switch page {
        case .settings:
            OpenNOWScreenBackground(style: .solid)
        case .home:
            OpenNOWScreenBackground(settings: store.settings, art: homeArt, tint: Color(hex: 0x15253A))
        default:
            OpenNOWScreenBackground(settings: store.settings)
        }
    }

    private var homeArt: URL? {
        ConsolePlaceholderPage.homeGames(store: store).first?.detailsArtworkUrl.flatMap(URL.init(string:))
    }
}

// MARK: - Top bar

private struct ConsoleTopBar: View {
    let title: String
    let battery: Int?

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        HStack(spacing: 12) {
            ConsoleProfileChip(summary: OpenNOWProfileSummary(store: store), signedIn: store.user != nil)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Text(title)
                .font(OpenNOWFont.nunito(metrics.titleTextSize, .black, relativeTo: .headline))
                .tracking(0.16)
                .foregroundStyle(theme.label)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                OpenNOWSessionChip()
                ConsoleStatusChip(region: StreamRegion.displayName(preferred: store.settings.preferredRegion,
                                                                    in: store.availableRegions),
                                  battery: battery)
            }
            .layoutPriority(1)
        }
        .openNowChromeText()
        .frame(height: metrics.chipHeight)
    }
}

/// The console profile chip (`AppChrome.qml:64-121`): avatar, name and tier, or "SIGNED OUT".
/// Information only, as on desktop.
struct ConsoleProfileChip: View {
    let summary: OpenNOWProfileSummary
    var signedIn = true

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    private var badge: String? { summary.tier ?? (signedIn ? nil : "SIGNED OUT") }

    var body: some View {
        HStack(spacing: 9) {
            OpenNOWAvatar(initial: summary.initial, size: metrics.isPad ? 32 : 30)
            Text(summary.name)
                .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                .foregroundStyle(theme.label)
                .lineLimit(1)
                .frame(maxWidth: metrics.isPad ? 160 : 110, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            if let badge {
                OpenNOWTierBadge(tier: badge)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: metrics.chipHeight)
        .background(theme.glassStrong, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.map { "\(summary.name), \($0)" } ?? summary.name)
    }
}

/// The console status chip (`AppChrome.qml:144-216`): the region with a `textMuted` dot, the
/// clock and, when the controller reports one, its battery (coral at 15 % or less). There is no
/// ping: iOS measures none for regions (§5.4).
struct ConsoleStatusChip: View {
    let region: String
    /// The controller's battery, 0–100, when it reports one.
    var battery: Int?
    /// Fixes the clock for tests; nil follows the minute.
    var now: Date?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        Group {
            if let now {
                content(now)
            } else {
                TimelineView(.everyMinute) { context in content(context.date) }
            }
        }
    }

    static func clockText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// What VoiceOver reads: the region, the time and the battery when known.
    static func accessibilitySummary(region: String, date: Date, battery: Int?) -> String {
        [region, clockText(date), battery.map { "Controller battery \($0)%" }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func content(_ date: Date) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle().fill(theme.textMuted).frame(width: 6, height: 6)
                Text(region).lineLimit(1)
            }
            divider
            Text(Self.clockText(date)).openNowNumeric()
            if let battery {
                divider
                HStack(spacing: 6) {
                    ConsoleBatteryIcon(percent: battery)
                    Text(verbatim: "\(battery)%").openNowNumeric()
                }
            }
        }
        .font(OpenNOWFont.mono(metrics.isPad ? 12 : 11, relativeTo: .caption))
        .foregroundStyle(theme.label)
        .padding(.horizontal, metrics.isPad ? 18 : 14)
        .frame(height: metrics.chipHeight)
        .background(theme.glassStrong, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilitySummary(region: region, date: date, battery: battery))
    }

    private var divider: some View {
        theme.seam.frame(width: 1, height: 16)
    }
}

/// A 16 × 10 battery outline with its fill, `mint` or `coral` at 15 % or less.
private struct ConsoleBatteryIcon: View {
    let percent: Int

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        HStack(spacing: 1) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .strokeBorder(theme.label, lineWidth: 1.5)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(percent <= 15 ? theme.coral : theme.mint)
                        .frame(width: max(2, 11 * CGFloat(min(100, percent)) / 100), height: 5)
                        .padding(.leading, 2.5)
                }
                .frame(width: 16, height: 10)
            theme.label.frame(width: 1.5, height: 4).clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Nav pill

/// The console nav pill (§5.4, `NavPill.qml` at console metrics): LB, Home, Library, Store,
/// Settings, Touch mode, RB. The current page is a `face` capsule with its name; the others are
/// icons. Every item is a 44 pt target; the LB and RB prompts show only with a controller.
struct OpenNOWConsoleNavPill: View {
    let selection: ConsolePage
    var showsShoulderGlyphs: Bool
    let onSelect: (ConsolePage) -> Void
    let onTouchMode: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        HStack(spacing: 3) {
            if showsShoulderGlyphs {
                ControllerGlyph(button: .lb, size: metrics.isPad ? 26 : 22)
                    .accessibilityHidden(true)
                    .padding(.trailing, 3)
            }
            ForEach(ConsolePage.primary) { page in
                item(title: page.navTitle, isSelected: page == selection) {
                    if let glyph = page.glyph { OpenNOWIcon(glyph, size: iconSide, relativeTo: .body) }
                } action: {
                    onSelect(page)
                }
            }
            item(title: "Touch mode", isSelected: false, hint: "Leaves console mode") {
                Image(systemName: "hand.tap")
                    .font(.system(size: iconSide - 2, weight: .medium))
                    .frame(width: iconSide, height: iconSide)
            } action: {
                onTouchMode()
            }
            if showsShoulderGlyphs {
                ControllerGlyph(button: .rb, size: metrics.isPad ? 26 : 22)
                    .accessibilityHidden(true)
                    .padding(.leading, 3)
            }
        }
        .padding(.horizontal, metrics.isPad ? 11 : 8)
        .frame(height: metrics.navPillHeight)
        .background(theme.glassStrong, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var iconSide: CGFloat { metrics.isPad ? 19 : 17 }

    private func item<Icon: View>(title: String, isSelected: Bool, hint: String? = nil,
                                  @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                icon()
                if isSelected {
                    Text(title)
                        .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .black, relativeTo: .subheadline))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(isSelected ? theme.faceText : theme.label.opacity(0.88))
            .padding(.leading, isSelected ? 10 : 0)
            .padding(.trailing, isSelected ? 14 : 0)
            .frame(minWidth: metrics.isPad ? 45 : 44)
            .frame(height: metrics.isPad ? 40 : 36)
            .background {
                if isSelected { Capsule().fill(theme.face) }
            }
            .frame(minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .accessibilityLabel(title)
        .accessibilityHint(hint ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            icon()
            Text(title)
        }
    }
}

// MARK: - Placeholder pages

/// What each console page shows until its console layout arrives: Home lays out the pinned games
/// as square tiles with the Add tile, the first one focused, as desktop opens Home; the others
/// offer touch mode.
struct ConsolePlaceholderPage: View {
    @Binding var page: ConsolePage
    let onTouchMode: () -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowConsoleMetrics) private var metrics

    /// The pinned games, in `favoriteGameIds` order (§5.6).
    @MainActor static func homeGames(store: OpenNOWStore) -> [CloudGame] {
        let byId = store.catalogPresentation.homeFavoriteGamesByID
        return store.settings.favoriteGameIds.compactMap { byId[$0] }
    }

    var body: some View {
        if page == .home {
            homeGrid
        } else {
            // The symbol goes first, then the page scrolls, when an iPhone in landscape is short.
            ViewThatFits(in: .vertical) {
                notice(systemImage: "gamecontroller")
                notice(systemImage: nil)
                ScrollView { notice(systemImage: nil) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func notice(systemImage: String?) -> some View {
        OpenNOWEmptyState(page == .details ? "Game details" : page.title,
                          systemImage: systemImage,
                          message: "This page is not ready for console mode yet. Switch to touch mode to use it.",
                          actionTitle: "Touch mode", action: onTouchMode)
            .fixedSize(horizontal: false, vertical: true)
            .openNowGlass(radius: metrics.isPad ? 21 : 16, strong: true)
            .frame(maxWidth: 520)
    }

    private var homeGrid: some View {
        let games = Self.homeGames(store: store)
        let padding: CGFloat = metrics.isPad ? 17 : 12
        return GeometryReader { proxy in
            let usable = proxy.size.width - padding * 2 + metrics.tileGap
            let columns = max(1, min(8, Int(usable / metrics.tilePitch)))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(metrics.squareTile), spacing: metrics.tileGap),
                                         count: columns),
                          alignment: .leading, spacing: metrics.tileGap) {
                    ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                        OpenNOWGameTile(kind: .game(game), focus: index == 0 ? .focused : .idle) {
                            page = .details
                        }
                    }
                    OpenNOWGameTile(kind: .add, focus: games.isEmpty ? .focused : .idle) {
                        page = .library
                    }
                }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .openNowGlass(radius: metrics.isPad ? 21 : 16)
        }
    }
}

#if DEBUG
/// `--opennow-console-page=<page>`: the console shell on that page over the preview catalog, with
/// every preview game pinned. `--opennow-controller-preview` reports a connected Xbox controller.
/// The pill's Touch mode item swaps to the touch shell, as console mode will.
struct ConsoleShellPreview: View {
    @State private var page: ConsolePage
    @State private var showsTouch = false
    @StateObject private var controllers: ConsoleControllerStatus

    init(page: ConsolePage, controllerPreview: Bool) {
        _page = State(initialValue: page)
        _controllers = StateObject(wrappedValue: ConsoleControllerStatus(preview: controllerPreview))
    }

    var body: some View {
        if showsTouch {
            MainTabView(initialPage: .store)
        } else {
            ConsoleShellView(page: $page, controllers: controllers) { showsTouch = true }
        }
    }
}
#endif
