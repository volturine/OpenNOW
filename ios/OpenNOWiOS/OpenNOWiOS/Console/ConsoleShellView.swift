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

    /// LB / RB: the previous or next primary page, wrapping as desktop's `cyclePrimaryRoute`
    /// does. Details counts as the page it was opened from, Home.
    func cycled(_ delta: Int) -> ConsolePage {
        let pages = Self.primary
        let index = pages.firstIndex(of: self) ?? 0
        return pages[(index + delta % pages.count + pages.count) % pages.count]
    }

    /// The nav pill item's focus id.
    var pillFocusID: String { "pill.\(rawValue)" }

    /// The console page that shows what a touch tab shows, so the place is kept when the shell
    /// swaps (`DesktopSettingsConsolePage.qml` "Keeps your place").
    init(_ tab: OpenNOWTab) {
        switch tab {
        case .home: self = .home
        case .library: self = .library
        case .store: self = .store
        case .settings: self = .settings
        }
    }

    /// The touch tab for this page; Details returns to Home.
    var tab: OpenNOWTab {
        switch self {
        case .home, .details: return .home
        case .library: return .library
        case .store: return .store
        case .settings: return .settings
        }
    }

    /// The page's resting hints, from desktop's per-screen map (§5.5): Home with a tile focused,
    /// Library and Store with an unpinned game, Details, and Settings with its rows focused.
    var defaultHints: (left: [OpenNOWHint], right: [OpenNOWHint]) {
        switch self {
        case .home: return Self.homeHints(.tile)
        case .library: return Self.libraryHints(.game(pinned: false))
        case .store: return Self.storeHints(.game(pinned: false))
        case .details: return Self.detailsHints(pinned: false, canPlay: true)
        case .settings: return ([OpenNOWHint(.b, "Sections")], [OpenNOWHint(.a, "Select")])
        }
    }

    /// Home's hints in each state (`HomeScreen.qml:426-431`): Y Search with X Edit tile and
    /// A Details on a game tile, A Add a game on the Add tile, B Cancel and A Place in move mode.
    /// With the Edit Home tile sheet open the left hint goes, as on desktop.
    static func homeHints(_ state: ConsoleHomeHintState) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        let search = [OpenNOWHint(.y, "Search")]
        let tile = [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")]
        switch state {
        case .tile: return (search, tile)
        case .add: return (search, [OpenNOWHint(.a, "Add a game")])
        case .move: return ([], [OpenNOWHint(.b, "Cancel"), OpenNOWHint(.a, "Place")])
        case .editing: return ([], tile)
        }
    }

    /// Library's hints (`LibraryScreen.qml:563-566`): View Search, then Y Pin to Home or Remove
    /// from Home and A Details while there is a game. X also opens details, without a hint, as on
    /// desktop. While the search field takes text, A ends the search.
    static func libraryHints(_ state: ConsoleGridHintState) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        let search = [OpenNOWHint(.view, "Search")]
        switch state {
        case .game(let pinned):
            return (search, [OpenNOWHint(.y, pinned ? "Remove from Home" : "Pin to Home"), OpenNOWHint(.a, "Details")])
        case .none, .error: return (search, [])
        case .searching: return ([], [OpenNOWHint(.a, "Done")])
        }
    }

    /// Details' hints (`GameDetailScreen.qml:592-593`): B Back, then Y Pin to Home or Remove from
    /// Home and A Play, while Play can start. Menu (Library options) has no hint, as on desktop.
    static func detailsHints(pinned: Bool, canPlay: Bool) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        let pin = OpenNOWHint(.y, pinned ? "Remove from Home" : "Pin to Home")
        return ([OpenNOWHint(.b, "Back")], canPlay ? [pin, OpenNOWHint(.a, "Play")] : [pin])
    }

    /// Store's hints (`StoreScreen.qml:316-318`): B Back, and A Details on a game or A Try again
    /// when the catalog failed.
    static func storeHints(_ state: ConsoleGridHintState) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        let back = [OpenNOWHint(.b, "Back")]
        switch state {
        case .game: return (back, [OpenNOWHint(.a, "Details")])
        case .error: return (back, [OpenNOWHint(.a, "Try again")])
        case .none, .searching: return (back, [])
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
/// Home, Library, Store and Details have their console layouts (steps 3d–3f); Settings is a
/// placeholder until its own arrives (step 3g).
struct ConsoleShellView: View {
    @Binding var page: ConsolePage
    @ObservedObject var controllers: ConsoleControllerStatus
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var home: ConsoleHomeModel
    /// Bumped per page when its search should take focus (Y on Home and View on Library ask
    /// Library's).
    var searchRequests: [ConsolePage: Int] = [:]
    @ObservedObject var library = ConsoleLibraryModel()
    @ObservedObject var storePage = ConsoleStoreModel()
    @ObservedObject var details = ConsoleDetailsModel()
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
                pageContent
                    .environment(\.openNowSearchRequest, searchRequests[page] ?? 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, metrics.isPad ? 20 : 10)
                bottomBar(metrics: metrics)
            }
            .padding(insets)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .openNowSideSheet(isPresented: editSheetPresented) {
            ConsoleHomeTileMenu(navigator: navigator, home: home, onOpenDetails: openDetails)
        } footer: {
            if controllers.isConnected { ConsoleSheetHintFooter() }
        }
        .openNowSideSheet(isPresented: filterSheetPresented, onBack: { [library, navigator] in
            library.back(navigator: navigator)
        }) {
            ConsoleLibraryFilterSheet(navigator: navigator, library: library)
        } footer: {
            if controllers.isConnected { ConsoleFilterSheetHintFooter(inSection: library.filterSection != nil) }
        }
        .openNowSideSheet(isPresented: detailsSheetPresented, onBack: { [details, navigator] in
            details.back(navigator: navigator)
        }) {
            ConsoleDetailsSheet(navigator: navigator, details: details, onRemoved: closeDetails)
        } footer: {
            if controllers.isConnected { ConsoleSheetHintFooter() }
        }
        // Play's launch: the server picker when it is on, else straight to the queue.
        .printedWasteLaunchSheet(pendingLaunchRequest: $details.launchRequest)
        // Around the sheet too, so its rows are focus stops.
        .consoleFocusFrames(navigator, page: page.rawValue, pillHome: page.pillFocusID)
        .onChangeCompat(of: page) { _ in resetPageState() }
        .onDisappear { resetPageState() }
        .background { background }
        .environment(\.consoleFocusNavigator, navigator)
        .environment(\.openNowShellMode, .console)
        .environment(\.openNowConsoleMetrics, metrics)
        .environment(\.openNowControllerGlyphs, controllers.glyphs)
        .statusBarHidden(true)
    }

    /// The page's hints, or none without a controller: prompts for buttons nobody can press are
    /// noise (§5.4). Home's depend on its state, Library's and Store's on their focused game.
    static func hints(for page: ConsolePage, controllerConnected: Bool,
                      home: ConsoleHomeHintState = .tile,
                      grid: ConsoleGridHintState = .game(pinned: false),
                      details: (pinned: Bool, canPlay: Bool) = (false, true)) -> (left: [OpenNOWHint], right: [OpenNOWHint]) {
        guard controllerConnected else { return ([], []) }
        switch page {
        case .home: return ConsolePage.homeHints(home)
        case .library: return ConsolePage.libraryHints(grid)
        case .store: return ConsolePage.storeHints(grid)
        case .details: return ConsolePage.detailsHints(pinned: details.pinned, canPlay: details.canPlay)
        default: return page.defaultHints
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .home:
            ConsoleHomeView(navigator: navigator, home: home, onOpenDetails: openDetails,
                            onAddGame: { page = .library })
        case .library:
            ConsoleLibraryView(navigator: navigator, library: library, controllerConnected: controllers.isConnected,
                               onOpenDetails: openDetails)
        case .store:
            ConsoleStoreView(navigator: navigator, model: storePage, onOpenDetails: openDetails)
        case .details:
            ConsoleDetailsView(navigator: navigator, details: details, controllerConnected: controllers.isConnected,
                               onOpenStreamSettings: openStreamSettings)
                .accessibilityAction(.escape, closeDetails)
        default:
            ConsolePlaceholderPage(page: $page, navigator: navigator, onTouchMode: onTouchMode)
        }
    }

    /// Leaving a page drops its sheet and any unplaced Home move, and ends Library's search, as
    /// desktop's screens do.
    private func resetPageState() {
        home.reset()
        library.closeFilters()
        library.cancelSearch()
        details.leave()
    }

    /// Details for a game, which B leaves for the page it was opened from.
    private func openDetails(_ game: CloudGame) {
        details.show(game, from: page, store: store)
        page = .details
    }

    /// B, the Back item or the escape gesture on Details.
    private func closeDetails() {
        page = details.returnPage
    }

    /// Details' Settings → Streaming: Settings, with the request for its Stream page left for the
    /// Settings page that takes it (`AppController.navigate("settings-streaming")`).
    private func openStreamSettings() {
        store.pendingSettingsRoute = .stream
        page = .settings
    }

    private var detailsSheetPresented: Binding<Bool> {
        Binding(get: { page == .details && details.sheet != nil },
                set: { if !$0 { details.closeSheet() } })
    }

    private var editSheetPresented: Binding<Bool> {
        Binding(get: { page == .home && home.isEditing },
                set: { if !$0 { home.closeEditMenu() } })
    }

    private var filterSheetPresented: Binding<Bool> {
        Binding(get: { page == .library && library.isFilterOpen },
                set: { open in
                    guard !open else { return }
                    library.closeFilters()
                    // Back on the pill, as desktop's `closeFilterSheet`; the games it was parked
                    // on may have gone with the filter.
                    navigator.requestFocus(ConsoleLibraryModel.filterFocusID)
                })
    }

    @ViewBuilder
    private func bottomBar(metrics: ConsoleMetrics) -> some View {
        let homeState = page == .home ? ConsoleHomeView.hintState(store: store, navigator: navigator, home: home) : .tile
        let gridState: ConsoleGridHintState = page == .library ? library.hintState(store: store)
            : page == .store ? storePage.hintState(store: store) : .none
        let detailsState = (pinned: details.game.map(store.isFavorite) ?? false, canPlay: details.canPlay(store: store))
        let hints = Self.hints(for: page, controllerConnected: controllers.isConnected, home: homeState,
                               grid: gridState, details: detailsState)
        OpenNOWHintBar(leftHints: hints.left, rightHints: hints.right) {
            if page.showsNavPill {
                OpenNOWConsoleNavPill(selection: page, showsShoulderGlyphs: controllers.isConnected,
                                      focusedItem: navigator.region == .pill ? navigator.focusedID : nil,
                                      onSelect: { page = $0 }, onTouchMode: onTouchMode)
            } else {
                // Details hides the pill, as desktop does; B goes back, and this is the way back
                // for touch and VoiceOver.
                ConsoleBackButton(action: closeDetails)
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
        case .library:
            // The focused game's art and desktop's Library and Store tints (`LibraryScreen.qml:175-178`,
            // `StoreScreen.qml:70-73`).
            OpenNOWScreenBackground(settings: store.settings, art: Self.art(library.selectedGame),
                                    tint: Color(hex: 0x354016))
        case .store:
            OpenNOWScreenBackground(settings: store.settings, art: Self.art(storePage.selectedGame(store: store)),
                                    tint: Color(hex: 0x18230F))
        case .details:
            ConsoleDetailsBackdrop(game: details.game)
        }
    }

    /// The focused tile's art, as desktop's Home backdrop follows the selection.
    private var homeArt: URL? {
        guard case .game(let game) = ConsoleHomeView.selection(store: store, navigator: navigator) else { return nil }
        return Self.art(game)
    }

    private static func art(_ game: CloudGame?) -> URL? {
        game?.detailsArtworkUrl.flatMap(URL.init(string:))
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

// MARK: - Hint

/// The first entry's hint (§5.2), shown once per install along the top of the console shell.
struct ConsoleModeHintToast: View {
    static let message = "Console mode · Menu for options · switch back in Settings"

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            OpenNOWIcon(.gamepad, size: 16, relativeTo: .subheadline)
                .accessibilityHidden(true)
            Text(Self.message)
                .font(OpenNOWFont.nunito(14, .bold, relativeTo: .subheadline))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.label)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: OpenNOWSpacing.hitTarget)
        .background(theme.glassStrong, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .padding(.horizontal, 24)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Nav pill

/// The console nav pill (§5.4, `NavPill.qml` at console metrics): LB, Home, Library, Store,
/// Settings, Touch mode, RB. The current page is a `face` capsule with its name; the others are
/// icons. Every item is a 44 pt target; the LB and RB prompts show only with a controller.
struct OpenNOWConsoleNavPill: View {
    static let touchModeFocusID = "pill.touch"

    let selection: ConsolePage
    var showsShoulderGlyphs: Bool
    /// The item console focus is on, by focus id, while focus is on the pill.
    var focusedItem: String?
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
                item(id: page.pillFocusID, title: page.navTitle, isSelected: page == selection) {
                    if let glyph = page.glyph { OpenNOWIcon(glyph, size: iconSide, relativeTo: .body) }
                } action: {
                    onSelect(page)
                }
            }
            item(id: Self.touchModeFocusID, title: "Touch mode", isSelected: false, hint: "Leaves console mode") {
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

    private func item<Icon: View>(id: String, title: String, isSelected: Bool, hint: String? = nil,
                                  @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        let focused = focusedItem == id
        return Button(action: action) {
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
            .openNowFocusFrame(radius: metrics.isPad ? 20 : 18, focus: focused ? .focused : .idle,
                               showsIdleBorder: false)
            .frame(minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .consoleFocusable(id: id, region: .pill, onActivate: action)
        .accessibilityLabel(title)
        .accessibilityHint(hint ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            icon()
            Text(title)
        }
    }
}

// MARK: - Back

/// The Back item that stands where the nav pill would on Details: a `glassStrong` capsule at the
/// pill's height with a chevron and "Back".
struct ConsoleBackButton: View {
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left")
                    .font(.system(size: metrics.isPad ? 15 : 13, weight: .semibold))
                Text("Back")
                    .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .black, relativeTo: .subheadline))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(theme.label)
            .padding(.horizontal, metrics.isPad ? 18 : 14)
            .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: max(OpenNOWSpacing.hitTarget, metrics.navPillHeight))
            .background(theme.glassStrong, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Back")
        .accessibilityShowsLargeContentViewer()
    }
}

// MARK: - Placeholder pages

/// What each console page without its console layout yet shows: a notice offering touch mode.
struct ConsolePlaceholderPage: View {
    @Binding var page: ConsolePage
    @ObservedObject var navigator: ConsoleFocusNavigator
    let onTouchMode: () -> Void

    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        // The symbol goes first, then the page scrolls, when an iPhone in landscape is short.
        let id = "\(page.rawValue).touchMode"
        ViewThatFits(in: .vertical) {
            notice(systemImage: "gamecontroller", focus: navigator.focus(of: id))
            notice(systemImage: nil, focus: navigator.focus(of: id))
            ScrollView { notice(systemImage: nil, focus: navigator.focus(of: id)) }
        }
        .consoleFocusable(id: id, onActivate: onTouchMode)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notice(systemImage: String?, focus: OpenNOWConsoleFocus) -> some View {
        let radius: CGFloat = metrics.isPad ? 21 : 16
        return OpenNOWEmptyState(page.title,
                                 systemImage: systemImage,
                                 message: "This page is not ready for console mode yet. Switch to touch mode to use it.",
                                 actionTitle: "Touch mode", action: onTouchMode)
            .fixedSize(horizontal: false, vertical: true)
            .openNowGlass(radius: radius, strong: true)
            .openNowFocusFrame(radius: radius, focus: focus, showsIdleBorder: false)
            .frame(maxWidth: 520)
    }
}

#if DEBUG
/// `--opennow-console-page=<page>`: the console shell on that page over the preview catalog, with
/// every preview game pinned and the first one wide. `--opennow-controller-preview` reports a connected Xbox controller.
/// The pill's Touch mode item swaps to the touch shell, as console mode will.
struct ConsoleShellPreview: View {
    @State private var page: ConsolePage
    @State private var showsTouch = false
    @StateObject private var controllers: ConsoleControllerStatus
    @StateObject private var navigator = ConsoleFocusNavigator()
    @StateObject private var home = ConsoleHomeModel()
    @StateObject private var library = ConsoleLibraryModel()
    @StateObject private var storePage = ConsoleStoreModel()
    @StateObject private var details = ConsoleDetailsModel()

    init(page: ConsolePage, controllerPreview: Bool) {
        _page = State(initialValue: page)
        _controllers = StateObject(wrappedValue: ConsoleControllerStatus(preview: controllerPreview))
    }

    var body: some View {
        if showsTouch {
            MainTabView(initialPage: .store)
        } else {
            ConsoleShellView(page: $page, controllers: controllers, navigator: navigator, home: home,
                             library: library, storePage: storePage, details: details) {
                showsTouch = true
            }
            .task { await showHomeState() }
            .task {
                await showDetailsGame()
                await showDetailsState()
            }
        }
    }

    @EnvironmentObject private var store: OpenNOWStore

    /// `--opennow-console-page=details` shows the first preview game, opened from Home. After the
    /// app has finished launching: Details scrolls Play into view, and a scroll made while the
    /// app launches is dropped.
    private func showDetailsGame() async {
        guard page == .details, details.game == nil else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        details.show(OpenNOWStore.debugStorePreviewGames[0], from: .home, store: store)
    }

    /// `--opennow-console-details-state=stores|options|remove`: Details' store choice, Library
    /// options, or the check before removing an added game, for screenshots without a controller.
    private func showDetailsState() async {
        let prefix = "--opennow-console-details-state="
        guard page == .details,
              let state = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(prefix) })?
                .dropFirst(prefix.count) else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        switch state {
        case "stores":
            details.openStores(navigator: navigator, store: store)
        case "options", "remove":
            details.openOptions(navigator: navigator)
            if state == "remove" {
                try? await Task.sleep(nanoseconds: 300_000_000)
                details.run(.removeAddedGame, store: store, navigator: navigator) { _ in }
            }
        default:
            break
        }
    }

    /// `--opennow-console-home-state=edit|move`: the Edit Home tile sheet, or move mode, on the
    /// first pinned game, for screenshots without a controller.
    private func showHomeState() async {
        let prefix = "--opennow-console-home-state="
        guard let state = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(prefix) })?
            .dropFirst(prefix.count) else { return }
        // After the preview catalog and pins are installed.
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard let game = ConsoleHomeView.homeGames(store: store).first else { return }
        home.openEditMenu(game)
        if state == "move" {
            home.beginMove(pinned: store.settings.favoriteGameIds)
        }
    }
}
#endif
