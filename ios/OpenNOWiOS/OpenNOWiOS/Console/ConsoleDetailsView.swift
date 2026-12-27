import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Model

/// The console Details page's state, kept by the shell: the game it shows and the page it was
/// opened from, the launcher chosen for Play, the open side sheet (store choice, Library options or
/// the removal check), the launch it hands to the server picker, and the last action's status
/// line (`GameDetailScreen.qml` `cloudLibraryStatus`).
@MainActor
final class ConsoleDetailsModel: ObservableObject {
    /// The side sheets (`GameDetailScreen.qml:597-648`).
    enum Sheet: Equatable {
        /// PLAY ON › Choose a store, when there are more stores than inline chips.
        case stores
        /// Library options, the actions the touch sheet's ⋯ menu has.
        case options
        /// Remove from Added Games?, a level under Library options.
        case confirmRemove
        /// Remove from Library?, a level under Library options.
        case confirmLibraryRemoval
        /// Stream settings (X): the game's own resolution, frame rate and bitrate, each row
        /// showing its value or the global one it follows, and Reset to defaults.
        case streamSettings
        /// One of those settings' choices, a level under Stream settings.
        case streamSetting(GameStreamSettingsField)
    }

    /// One Library options row. Only actions the touch details sheet already offers (§5.5).
    enum LibraryOption: Equatable, Identifiable {
        case share(URL)
        case setDefaultLauncher(store: String)
        case viewOnStore(name: String, url: URL)
        case copyAppID(String)
        case removeAddedGame
        case removeFromLibrary(store: String)

        var id: String {
            switch self {
            case .share: return "share"
            case .setDefaultLauncher: return "default.set"
            case .viewOnStore(let name, let url): return "store.\(name).\(url.absoluteString)"
            case .copyAppID: return "appid"
            case .removeAddedGame: return "remove"
            case .removeFromLibrary: return "library.remove"
            }
        }

        var title: String {
            switch self {
            case .share: return "Share"
            case .setDefaultLauncher: return "Set as Default Launcher"
            case .viewOnStore(let name, _): return "View on \(name)"
            case .copyAppID: return "Copy App ID"
            case .removeAddedGame: return "Remove from Added Games"
            case .removeFromLibrary: return "Remove from Library"
            }
        }

        var summary: String? {
            switch self {
            case .share: return "A link that opens this game in OpenNOW"
            case .setDefaultLauncher(let store): return "Play starts on \(store) on every device"
            case .viewOnStore: return "Opens the store page"
            case .copyAppID(let id): return id
            case .removeAddedGame: return "Takes it off this account’s added games"
            case .removeFromLibrary(let store): return "Takes the \(store) version off your GeForce NOW library"
            }
        }

        var systemImage: String {
            switch self {
            case .share: return "square.and.arrow.up"
            case .setDefaultLauncher: return "pin"
            case .viewOnStore: return "arrow.up.right.square"
            case .copyAppID: return "doc.on.doc"
            case .removeAddedGame, .removeFromLibrary: return "minus.circle"
            }
        }

        var focusID: String { "details.option.\(id)" }
    }

    static let playFocusID = "details.play"
    static let pinFocusID = "details.pin"
    static let optionsFocusID = "details.options"
    static let streamSettingsFocusID = "details.streamSettings"
    static let streamResetFocusID = "details.stream.reset"
    static let moreStoresFocusID = "details.stores"
    static let removeCancelFocusID = "details.remove.cancel"
    static let removeConfirmFocusID = "details.remove.confirm"
    /// Desktop shows the stores as chips up to four, then the chosen one and "All N stores ›".
    static let maxInlineStores = 4

    static func chipFocusID(_ option: GameLaunchOption) -> String { "details.chip.\(option.id)" }

    static func storeChoiceFocusID(_ option: GameLaunchOption) -> String { "details.store.\(option.id)" }

    static func streamFieldFocusID(_ field: GameStreamSettingsField) -> String { "details.stream.\(field.rawValue)" }

    static func streamChoiceFocusID(_ choice: GameStreamSettingsChoice) -> String { "details.stream.choice.\(choice.id)" }

    @Published private(set) var game: CloudGame?
    /// The primary page B goes back to.
    @Published private(set) var returnPage: ConsolePage = .home
    @Published private(set) var selectedOptionID: String?
    @Published private(set) var sheet: Sheet?
    /// The launch Play asked for; the shell's server picker (or the store) takes it from here.
    @Published var launchRequest: GameLaunchRequest?
    /// The system share sheet is up over the console.
    @Published private(set) var isSharing = false
    /// What the last Library option did, under the action buttons.
    @Published private(set) var status: String?

    /// Shows `game`, opened from `page`, with the launcher Play would use chosen as the touch
    /// sheet chooses it: the saved default, else the first owned store, else the first.
    func show(_ game: CloudGame, from page: ConsolePage, store: OpenNOWStore) {
        self.game = game
        if page != .details { returnPage = page }
        sheet = nil
        status = nil
        let options = store.launchOptions(for: game)
        selectedOptionID = (store.defaultLaunchOption(for: game) ?? options.first(where: \.isOwned) ?? options.first)?.id
    }

    /// Leaving the page closes its sheet and clears the status line.
    func leave() {
        sheet = nil
        status = nil
    }

    /// While the server picker, a launch conflict or the share sheet is up, the controller drives
    /// that and not the page underneath.
    var holdsControllerInput: Bool { launchRequest != nil || isSharing }

    // MARK: Stores

    func options(store: OpenNOWStore) -> [GameLaunchOption] {
        game.map(store.launchOptions(for:)) ?? []
    }

    /// The launcher Play uses: the chosen chip while it is still offered, else the saved default,
    /// else the first.
    func currentOption(store: OpenNOWStore) -> GameLaunchOption? {
        let options = options(store: store)
        return options.first { $0.id == selectedOptionID }
            ?? game.flatMap(store.defaultLaunchOption(for:)) ?? options.first
    }

    /// The PLAY ON chips (`GameDetailScreen.qml` `chipEntries`): every store up to four; past
    /// that the chosen one, and `showsMore` for the "All N stores ›" chip.
    func chips(store: OpenNOWStore) -> (options: [GameLaunchOption], showsMore: Bool) {
        let options = options(store: store)
        guard options.count > Self.maxInlineStores else { return (options, false) }
        return (currentOption(store: store).map { [$0] } ?? [], true)
    }

    func ownership(_ option: GameLaunchOption, store: OpenNOWStore) -> GameDetailsOwnership? {
        guard let game else { return nil }
        return GameDetailsOwnership.of(option, launcherCount: options(store: store).count,
                                       gameInLibrary: GameDetailsOwnership.gameInLibrary(game, store: store))
    }

    func select(_ option: GameLaunchOption) {
        selectedOptionID = option.id
    }

    // MARK: Actions

    /// Why Play cannot start a stream at all here, as the touch sheet says it.
    func launchUnavailableMessage(store: OpenNOWStore) -> String? {
        if !OpenNOWPlatform.supportsEmbeddedStreamer { return OpenNOWPlatform.streamingUnavailableReason }
        if game != nil, options(store: store).isEmpty { return "This game doesn't expose launch targets yet." }
        return nil
    }

    func canPlay(store: OpenNOWStore) -> Bool {
        game != nil && launchUnavailableMessage(store: store) == nil
    }

    /// A on Play: asks for a launch on the chosen store. A membership the game needs is said
    /// instead, as the touch sheet's alert does; the notice above the buttons already shows it.
    func play(store: OpenNOWStore) {
        guard let game, canPlay(store: store) else { return }
        if let restriction = store.launchRestrictionMessage(for: game) {
            Self.announce(restriction)
            return
        }
        Haptics.medium()
        launchRequest = GameLaunchRequest(game: game, launchOption: currentOption(store: store))
    }

    /// Y, or the Add to favourites button.
    func togglePin(store: OpenNOWStore) {
        guard let game else { return }
        let pinned = store.isFavorite(game)
        store.toggleFavorite(game)
        Self.announce(pinned ? "Removed from favourites" : "Added to favourites")
    }

    // MARK: Sheets

    /// Menu, or the Library options button. Focus waits on the button under the sheet, as
    /// desktop's `focusOrigin`, and goes back to it when the sheet closes.
    func openOptions(navigator: ConsoleFocusNavigator) {
        guard game != nil, sheet == nil else { return }
        navigator.requestFocus(Self.optionsFocusID)
        sheet = .options
    }

    /// "All N stores ›": the stores, with focus on the chosen one.
    func openStores(navigator: ConsoleFocusNavigator, store: OpenNOWStore) {
        guard game != nil, sheet == nil else { return }
        navigator.requestFocus(Self.moreStoresFocusID)
        sheet = .stores
        if let current = currentOption(store: store) {
            navigator.requestSheetFocus(Self.storeChoiceFocusID(current))
        }
    }

    /// X, or the Stream settings button: the game's own stream settings, focus on the first.
    func openStreamSettings(navigator: ConsoleFocusNavigator) {
        guard game != nil, sheet == nil else { return }
        navigator.requestFocus(Self.streamSettingsFocusID)
        sheet = .streamSettings
        navigator.requestSheetFocus(Self.streamFieldFocusID(GameStreamSettingsField.allCases[0]))
    }

    /// A on a stream setting: its choices, a level down, focus on the current one.
    func openStreamSetting(_ field: GameStreamSettingsField, store: OpenNOWStore, navigator: ConsoleFocusNavigator) {
        guard let game, sheet == .streamSettings else { return }
        sheet = .streamSetting(field)
        let current = field.choices(override: store.gameStreamOverride(for: game), global: store.settings,
                                    membershipTier: store.streamMembershipTier).first(where: \.isCurrent)
        if let current { navigator.requestSheetFocus(Self.streamChoiceFocusID(current)) }
    }

    /// A on a choice: saved as the game's own, back to the settings with focus on the field.
    func chooseStreamSetting(_ choice: GameStreamSettingsChoice, field: GameStreamSettingsField,
                             store: OpenNOWStore, navigator: ConsoleFocusNavigator) {
        guard let game, choice.isEnabled else { return }
        store.setGameStreamOverride(choice.result, for: game)
        sheet = .streamSettings
        navigator.requestSheetFocus(Self.streamFieldFocusID(field))
    }

    func closeSheet() {
        sheet = nil
    }

    /// B or the escape gesture: from the removal check back to Library options, and from a stream
    /// setting's choices back to Stream settings. Returns false at a sheet's top level, where it
    /// closes.
    func back(navigator: ConsoleFocusNavigator) -> Bool {
        switch sheet {
        case .confirmRemove:
            sheet = .options
            navigator.requestSheetFocus(LibraryOption.removeAddedGame.focusID)
            return true
        case .confirmLibraryRemoval:
            sheet = .options
            navigator.requestSheetFocus(LibraryOption.removeFromLibrary(store: "").focusID)
            return true
        case .streamSetting(let field):
            sheet = .streamSettings
            navigator.requestSheetFocus(Self.streamFieldFocusID(field))
            return true
        default:
            return false
        }
    }

    /// Choose a store: it becomes the one Play uses, and the sheet closes.
    func chooseStore(_ option: GameLaunchOption) {
        select(option)
        sheet = nil
    }

    func importedGame(store: OpenNOWStore) -> CloudGame? {
        guard let game else { return nil }
        return store.importedGames.first { catalogStableGameKey($0) == catalogStableGameKey(game) }
    }

    /// The ⋯ menu's actions, in its order: Share, the default launcher, the store pages, Copy
    /// App ID and, for a game added by hand, taking it out again.
    func libraryOptions(store: OpenNOWStore) -> [LibraryOption] {
        guard let game else { return [] }
        let current = currentOption(store: store)
        var result: [LibraryOption] = []
        if let url = GFNGameImportReference.shareURL(game: game, option: current) {
            result.append(.share(url))
        }
        if let current, store.canSetDefaultLauncher(current, for: game) {
            result.append(.setDefaultLauncher(store: storeDisplayName(current.storefront)))
        }
        var seen: [(String, URL)] = []
        for option in options(store: store) {
            guard let url = option.externalStoreURL else { continue }
            let name = storeDisplayName(option.storefront)
            guard !seen.contains(where: { $0.0 == name && $0.1 == url }) else { continue }
            seen.append((name, url))
            result.append(.viewOnStore(name: name, url: url))
        }
        if let appID = game.launchAppId ?? game.uuid {
            result.append(.copyAppID(appID))
        }
        if importedGame(store: store) != nil {
            result.append(.removeAddedGame)
        }
        if let current, store.canRemoveFromLibrary(current, of: game) {
            result.append(.removeFromLibrary(store: storeDisplayName(current.storefront)))
        }
        return result
    }

    /// Runs a Library option. Removal asks first, a level down in the sheet; the store page and
    /// Share hand off to the system.
    func run(_ option: LibraryOption, store: OpenNOWStore, navigator: ConsoleFocusNavigator,
             openURL: (URL) -> Void) {
        guard let game else { return }
        switch option {
        case .share(let url):
            sheet = nil
            #if canImport(UIKit)
            isSharing = ConsoleShareSheet.present(url) { [weak self] in self?.isSharing = false }
            #endif
        case .setDefaultLauncher:
            if let current = currentOption(store: store) { store.setDefaultLauncher(current, for: game) }
            finish("Default launcher set")
        case .viewOnStore(_, let url):
            sheet = nil
            openURL(url)
        case .copyAppID(let id):
            #if canImport(UIKit)
            UIPasteboard.general.string = id
            #endif
            Haptics.light()
            finish("App ID copied")
        case .removeAddedGame:
            sheet = .confirmRemove
            navigator.requestSheetFocus(Self.removeCancelFocusID)
        case .removeFromLibrary:
            sheet = .confirmLibraryRemoval
            navigator.requestSheetFocus(Self.removeCancelFocusID)
        }
    }

    /// The removal check's Remove: the added game goes, and so does this page, back to where it
    /// was opened from. Returns whether it went.
    @discardableResult
    func confirmRemove(store: OpenNOWStore) -> Bool {
        guard let imported = importedGame(store: store) else { return false }
        sheet = nil
        store.removeImportedGame(imported)
        Self.announce("Removed from Added Games")
        return true
    }

    func confirmLibraryRemoval(store: OpenNOWStore) {
        guard let game, let current = currentOption(store: store) else { return }
        sheet = nil
        store.removeFromLibraryReportingFailure(current, of: game)
    }

    /// Stream settings' reset: the game follows the global settings again.
    func resetStreamSettings(store: OpenNOWStore) {
        guard let game else { return }
        store.resetGameStreamOverride(for: game)
        finish(String(localized: "Stream settings reset"))
    }

    private func finish(_ message: String) {
        sheet = nil
        status = message
        Self.announce(message)
    }

    static func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}

// MARK: - Page

/// Console Details (§5.6, `GameDetailScreen.qml`): the game's art on the right, fading into the
/// shell; on the left the publisher and genre, the title and two lines of description; PLAY ON
/// with a chip per store (owned or not in library, a check on the one Play uses); then Play (A),
/// Add to favourites / Remove from favourites (Y) and Library options (Menu). The NEXT LAUNCH REQUESTS panel
/// sits beside them, or under them when the page is narrow. The page scrolls when it is short,
/// following focus.
struct ConsoleDetailsView: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var details: ConsoleDetailsModel
    var controllerConnected = true
    /// Settings → Streaming.
    let onOpenStreamSettings: () -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scale: CGFloat { metrics.scale }

    var body: some View {
        GeometryReader { proxy in
            let sideBySide = proxy.size.width >= (metrics.isPad ? 760 : 600)
            ScrollViewReader { scroller in
                ScrollView {
                    Group {
                        if let game = details.game {
                            content(game, sideBySide: sideBySide)
                        } else {
                            emptyNotice
                        }
                    }
                    .padding(.horizontal, (19 * scale).rounded())
                    .padding(.top, metrics.isPad ? 36 : 4)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onChangeCompat(of: navigator.focusedID) { _ in
                    withAnimation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion)) {
                        revealFocus(scroller)
                    }
                }
                .onAppear {
                    // Desktop's details open on Play. After the shell has switched the navigator
                    // to this page, so the request is not dropped with the page it was made on.
                    // Revealed here too: when Play already had focus the focus change never fires.
                    DispatchQueue.main.async {
                        focusFirstAction()
                        revealFocus(scroller)
                    }
                }
                // A new size (an iPad rotating) brings the focused chip or button back into view.
                .onChangeCompat(of: proxy.size) { _ in
                    DispatchQueue.main.async { revealFocus(scroller) }
                }
                .onChangeCompat(of: details.game?.id) { _ in
                    focusFirstAction()
                    // Once the new game's chips and buttons are laid out.
                    DispatchQueue.main.async { revealFocus(scroller) }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func focusFirstAction() {
        navigator.requestFocus(details.canPlay(store: store) ? ConsoleDetailsModel.playFocusID
                               : ConsoleDetailsModel.pinFocusID)
    }

    /// Scrolls the least amount that shows the focused chip or button and its focus ring, and not
    /// at all when it is already in view, so a short page (an iPhone in landscape, large text)
    /// keeps as much of the title above it as fits. Desktop always shows the title above Play.
    private func revealFocus(_ scroller: ScrollViewProxy) {
        guard navigator.region == .page, let id = navigator.focusedID,
              Self.revealedIDs.contains(id) || id.hasPrefix("details.chip.") else { return }
        scroller.scrollTo(Self.revealID(id))
    }

    private static let revealedIDs = [ConsoleDetailsModel.playFocusID, ConsoleDetailsModel.pinFocusID,
                                       ConsoleDetailsModel.optionsFocusID, ConsoleDetailsModel.moreStoresFocusID,
                                       ConsoleDetailsModel.streamSettingsFocusID]

    /// The scroll target around a focusable chip or button: its frame plus the focus ring's reach.
    fileprivate static func revealID(_ focusID: String) -> String { "details.reveal.\(focusID)" }

    // MARK: Layout

    private func content(_ game: CloudGame, sideBySide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heroCopy(game)
            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: metrics.isPad ? 32 : 20) {
                        actionsColumn(game)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        requestsPanel
                            .frame(width: metrics.isPad ? 330 : 250)
                    }
                } else {
                    VStack(alignment: .leading, spacing: metrics.isPad ? 28 : 18) {
                        actionsColumn(game)
                        requestsPanel.frame(maxWidth: 420)
                    }
                }
            }
            .padding(.top, metrics.isPad ? 39 : 16)
        }
    }

    /// Overline (publisher · genre), the title and two lines of description (`heroCopy`).
    private func heroCopy(_ game: CloudGame) -> some View {
        VStack(alignment: .leading, spacing: metrics.isPad ? 4 : 2) {
            if let line = OpenNOWConsoleStores.publisherLine(game) {
                Text(line)
                    .openNowOverline(metrics.isPad ? 12 : 11)
                    .foregroundStyle(theme.textMuted)
            }
            Text(game.title)
                .font(OpenNOWFont.nunito(metrics.isPad ? 60 : 30, .black, relativeTo: .largeTitle))
                .tracking(metrics.isPad ? -1.8 : -1)
                .foregroundStyle(theme.label)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let description = [game.longDescription, game.summary]
                .compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty }) {
                Text(description)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 15 : 13, .semiBold, relativeTo: .subheadline))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(2)
                    .frame(maxWidth: (760 * scale).rounded(), alignment: .leading)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: (860 * scale).rounded(), alignment: .leading)
    }

    private func actionsColumn(_ game: CloudGame) -> some View {
        VStack(alignment: .leading, spacing: metrics.isPad ? 10 : 8) {
            playOn(game)
            notices(game)
            actions(game)
                .padding(.top, metrics.isPad ? 16 : 8)
            if let status = details.status {
                Text(status)
                    .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .bold, relativeTo: .footnote))
                    .foregroundStyle(theme.textMuted)
                    .accessibilityHidden(true) // announced when it is set
            }
        }
    }

    // MARK: PLAY ON

    @ViewBuilder
    private func playOn(_ game: CloudGame) -> some View {
        let chips = details.chips(store: store)
        if !chips.options.isEmpty {
            Text("PLAY ON")
                .openNowOverline(metrics.isPad ? 12 : 11)
                .foregroundStyle(theme.textMuted)
                .accessibilityAddTraits(.isHeader)
            let current = details.currentOption(store: store)
            let saved = store.defaultLaunchOption(for: game)
            OpenNOWWrapLayout(spacing: metrics.isPad ? 10 : 8, rowPitch: chipHeight + (metrics.isPad ? 12 : 10)) {
                ForEach(chips.options) { option in
                    let id = ConsoleDetailsModel.chipFocusID(option)
                    ConsoleDetailsStoreChip(option: option, ownership: details.ownership(option, store: store),
                                            isSelected: option.id == current?.id,
                                            isDefault: option.id == saved?.id,
                                            focus: navigator.focus(of: id)) {
                        navigator.requestFocus(id)
                        details.select(option)
                    }
                    .consoleFocusable(id: id, onActivate: { details.select(option) })
                    .detailsRevealTarget(id)
                }
                if chips.showsMore {
                    moreStoresChip(count: details.options(store: store).count)
                }
            }
        }
    }

    private var chipHeight: CGFloat { max(OpenNOWSpacing.hitTarget, (72 * scale).rounded()) }

    private func moreStoresChip(count: Int) -> some View {
        let id = ConsoleDetailsModel.moreStoresFocusID
        let radius = (24 * scale).rounded()
        // Parked while its sheet is open, however the sheet was opened.
        let focus: OpenNOWConsoleFocus = details.sheet == .stores ? .parked : navigator.focus(of: id)
        let open = { details.openStores(navigator: navigator, store: store) }
        return Button(action: open) {
            Text("All \(count) stores ›")
                .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .black, relativeTo: .subheadline))
                .foregroundStyle(theme.label)
                .lineLimit(1)
                .padding(.horizontal, (24 * scale).rounded())
                .frame(height: chipHeight)
                .background(theme.shell.opacity(0.7), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .openNowFocusFrame(radius: radius, focus: focus)
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .consoleFocusable(id: id, onActivate: open)
        .accessibilityLabel("All \(count) stores")
        .detailsRevealTarget(id)
    }

    // MARK: Notices and actions

    @ViewBuilder
    private func notices(_ game: CloudGame) -> some View {
        if let restriction = store.launchRestrictionMessage(for: game) {
            Text(restriction)
                .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .bold, relativeTo: .footnote))
                .foregroundStyle(theme.warningText)
                .lineLimit(3)
                .padding(.top, 4)
        }
        if let unavailable = details.launchUnavailableMessage(store: store), !unavailable.isEmpty {
            Text(unavailable)
                .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .bold, relativeTo: .footnote))
                .foregroundStyle(theme.textMuted)
                .lineLimit(3)
                .padding(.top, 4)
        }
    }

    private func actions(_ game: CloudGame) -> some View {
        let pinned = store.isFavorite(game)
        let canPlay = details.canPlay(store: store)
        let play = { details.play(store: store) }
        let pin = { details.togglePin(store: store) }
        let options = { details.openOptions(navigator: navigator) }
        let streamSettings = { details.openStreamSettings(navigator: navigator) }
        let streamSettingsOpen: Bool = {
            switch details.sheet {
            case .streamSettings, .streamSetting: return true
            default: return false
            }
        }()
        return OpenNOWWrapLayout(spacing: metrics.isPad ? 14 : 10, rowPitch: chipHeight + (metrics.isPad ? 14 : 10)) {
            ConsoleDetailsActionButton(title: canPlay ? "Play" : "Play Unavailable", button: .a, icon: .lucide(.play),
                                       primary: true, showsControllerGlyph: controllerConnected,
                                       focus: navigator.focus(of: ConsoleDetailsModel.playFocusID)) {
                navigator.requestFocus(ConsoleDetailsModel.playFocusID)
                play()
            }
            .disabled(!canPlay)
            .consoleFocusable(id: ConsoleDetailsModel.playFocusID, enabled: canPlay, onActivate: play)
            .detailsRevealTarget(ConsoleDetailsModel.playFocusID)

            ConsoleDetailsActionButton(title: pinned ? "Remove from favourites" : "Add to favourites", button: .y,
                                       icon: .lucide(pinned ? .starFill : .star),
                                       iconTint: pinned ? ThemeAccent.amber.color : nil,
                                       showsControllerGlyph: controllerConnected,
                                       focus: navigator.focus(of: ConsoleDetailsModel.pinFocusID)) {
                navigator.requestFocus(ConsoleDetailsModel.pinFocusID)
                pin()
            }
            .consoleFocusable(id: ConsoleDetailsModel.pinFocusID, onActivate: pin)
            .detailsRevealTarget(ConsoleDetailsModel.pinFocusID)

            ConsoleDetailsActionButton(title: "Library options", button: .menu, icon: .symbol("ellipsis"),
                                       showsControllerGlyph: controllerConnected,
                                       focus: [.options, .confirmRemove, .confirmLibraryRemoval].contains(details.sheet)
                                           ? .parked : navigator.focus(of: ConsoleDetailsModel.optionsFocusID),
                                       action: options)
            .consoleFocusable(id: ConsoleDetailsModel.optionsFocusID, onActivate: options)
            .detailsRevealTarget(ConsoleDetailsModel.optionsFocusID)

            ConsoleDetailsActionButton(title: String(localized: "Stream settings"), button: .x,
                                       icon: .symbol("slider.horizontal.3"),
                                       showsControllerGlyph: controllerConnected,
                                       focus: streamSettingsOpen
                                           ? .parked : navigator.focus(of: ConsoleDetailsModel.streamSettingsFocusID),
                                       action: streamSettings)
            .consoleFocusable(id: ConsoleDetailsModel.streamSettingsFocusID, onActivate: streamSettings)
            .detailsRevealTarget(ConsoleDetailsModel.streamSettingsFocusID)
        }
    }

    // MARK: NEXT LAUNCH REQUESTS

    private var requestsPanel: some View {
        let game = details.game
        let requests = GameDetailsLaunchRequests(
            settings: game.map(store.streamSettings(for:)) ?? store.settings,
            membershipTier: store.streamMembershipTier,
            regions: store.availableRegions
        )
        let override = game.flatMap(store.gameStreamOverride(for:))
        let customPicture = GameStreamSettingsField.resolution.isSet(in: override)
            || GameStreamSettingsField.frameRate.isSet(in: override)
        let padding = (29 * scale).rounded()
        return VStack(alignment: .leading, spacing: metrics.isPad ? 11 : 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    requestsTitle
                    Spacer(minLength: 8)
                    streamSettingsLink
                }
                VStack(alignment: .leading, spacing: 0) {
                    requestsTitle
                    streamSettingsLink
                }
            }
            // The link keeps its 44 pt height without pushing the title away from the edge.
            .padding(.vertical, -10)
            requestRow(String(localized: "Picture"), requests.picture, isCustom: customPicture)
            requestRow(String(localized: "Codec"), requests.codec)
            requestRow(String(localized: "Max Bitrate"), requests.bitrate,
                       isCustom: GameStreamSettingsField.maxBitrate.isSet(in: override))
            requestRow(String(localized: "Region"), requests.region, showsDot: true)
            Text("The rig decides the final stream. These are requests, shown before launch only.")
                .font(OpenNOWFont.nunito(metrics.isPad ? 12 : 11, .semiBold, relativeTo: .caption))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openNowGlass(radius: (32 * scale).rounded(), strong: true)
        .accessibilityElement(children: .contain)
    }

    private var requestsTitle: some View {
        HStack(spacing: 8) {
            Text("NEXT LAUNCH REQUESTS")
                .openNowOverline(11, lineLimit: nil)
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let game = details.game, store.hasGameStreamOverride(for: game) {
                GameStreamCustomBadge()
            }
        }
    }

    /// Settings → Streaming (`GameDetailScreen.qml:520-529`): a link for touch, as desktop's is
    /// for the pointer; the controller reaches streaming settings through the Settings page.
    private var streamSettingsLink: some View {
        Button(action: onOpenStreamSettings) {
            Text("Settings → Streaming")
                .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .extraBold, relativeTo: .footnote))
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
                .frame(minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open streaming settings")
    }

    /// `isCustom`: the game's own value, marked with a `focus` dot and "Custom".
    private func requestRow(_ label: String, _ value: String, showsDot: Bool = false,
                            isCustom: Bool = false) -> some View {
        let size: CGFloat = metrics.isPad ? 14 : 12
        let labelText = Text(label)
            .font(OpenNOWFont.nunito(size, .bold, relativeTo: .subheadline))
            .foregroundStyle(theme.textMuted)
        let valueText = HStack(spacing: 6) {
            if showsDot || isCustom {
                Circle().fill(isCustom ? theme.focus : theme.mint).frame(width: 7, height: 7)
            }
            Text(value)
                .font(OpenNOWFont.nunito(size, .extraBold, relativeTo: .subheadline))
                .foregroundStyle(theme.label)
                .lineLimit(1)
            if isCustom {
                Text("Custom")
                    .font(OpenNOWFont.nunito(size - 1, .extraBold, relativeTo: .footnote))
                    .foregroundStyle(theme.focus)
                    .lineLimit(1)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                labelText
                Spacer(minLength: 12)
                valueText
            }
            VStack(alignment: .leading, spacing: 1) {
                labelText
                valueText
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCustom ? String(localized: "\(label), \(value), custom for this game") : "\(label), \(value)")
    }

    private var emptyNotice: some View {
        VStack(spacing: 10) {
            Text("Choose a game")
                .font(OpenNOWFont.nunito(metrics.isPad ? 21 : 17, .black, relativeTo: .title3))
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            Text("Open a game from Home, Library or Store to see its details.")
                .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 13, .semiBold, relativeTo: .subheadline))
                .foregroundStyle(theme.textMuted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

// MARK: - Store chip

/// A PLAY ON chip (`GameDetailScreen.qml:298-368`): the store's disc, its name and the ownership
/// line, with a mint check on the store Play uses. Chosen chips are filled `face` 16 %.
private struct ConsoleDetailsStoreChip: View {
    let option: GameLaunchOption
    let ownership: GameDetailsOwnership?
    let isSelected: Bool
    let isDefault: Bool
    let focus: OpenNOWConsoleFocus
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let scale = metrics.scale
        let radius = (24 * scale).rounded()
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let ownedInk = colorScheme == .light ? theme.successText : theme.mint
        Button(action: action) {
            HStack(spacing: (14 * scale).rounded()) {
                OpenNOWStoreDisc(store: option.storefront, size: (42 * scale).rounded())
                VStack(alignment: .leading, spacing: 0) {
                    Text(storeDisplayName(option.storefront))
                        .font(OpenNOWFont.nunito(metrics.isPad ? 14 : 12, .black, relativeTo: .subheadline))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                    if let ownership {
                        Text(ownership.label)
                            .font(OpenNOWFont.nunito(11, .bold, relativeTo: .caption))
                            .foregroundStyle(ownership == .owned ? ownedInk : theme.textMuted)
                            .lineLimit(1)
                    }
                }
                if isSelected {
                    OpenNOWIcon(.check, size: metrics.isPad ? 16 : 13, relativeTo: .subheadline)
                        .foregroundStyle(ownedInk)
                }
            }
            .padding(.leading, (14 * scale).rounded())
            .padding(.trailing, (24 * scale).rounded())
            .frame(height: max(OpenNOWSpacing.hitTarget, (72 * scale).rounded()))
            .background(isSelected ? theme.face.opacity(0.16) : theme.shell.opacity(0.7), in: shape)
            .openNowFocusFrame(radius: radius, focus: focus)
            .contentShape(shape)
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(storeDisplayName(option.storefront))
        .accessibilityValue([ownership?.label, isDefault ? "Default launcher" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Action button

/// A console action button (`ConsoleActionButton.qml`): a capsule with the controller button's
/// glyph and the label. The primary one is filled `face`; the others are `face` 7 % with a seam.
/// Without a controller the glyph gives way to the action's icon.
struct ConsoleDetailsActionButton: View {
    enum Icon {
        case lucide(OpenNOWGlyph)
        case symbol(String)
    }

    let title: String
    let button: ControllerButton
    let icon: Icon
    var iconTint: Color?
    var primary = false
    var showsControllerGlyph = true
    var focus: OpenNOWConsoleFocus = .idle
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        let scale = metrics.scale
        let height = max(OpenNOWSpacing.hitTarget, (72 * scale).rounded())
        let ink = primary ? theme.faceText : theme.label
        let glyphSide = ((primary ? 34 : 30) * scale).rounded()
        Button(action: action) {
            HStack(spacing: ((primary ? 14 : 12) * scale).rounded()) {
                if showsControllerGlyph {
                    ControllerGlyph(button: button, size: glyphSide, tint: primary ? theme.faceText : nil)
                } else {
                    iconView
                        .foregroundStyle(iconTint ?? ink)
                        .frame(width: glyphSide, height: glyphSide)
                }
                Text(title)
                    .font(OpenNOWFont.nunito(primary ? (metrics.isPad ? 17 : 14) : (metrics.isPad ? 14 : 13),
                                             primary ? .black : .extraBold, relativeTo: .headline))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, (18 * scale).rounded())
            .padding(.trailing, ((primary ? 36 : 28) * scale).rounded())
            .frame(minWidth: (160 * scale).rounded())
            .frame(height: height)
            .background(primary ? theme.face : theme.face.opacity(0.07), in: Capsule())
            .openNowFocusFrame(radius: height / 2, focus: focus, showsIdleBorder: !primary)
            .contentShape(Capsule())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        // One element: the glyph names the button, which VoiceOver need not read.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(focus.isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var iconView: some View {
        let size: CGFloat = metrics.isPad ? 18 : 15
        switch icon {
        case .lucide(let glyph):
            OpenNOWIcon(glyph, size: size, relativeTo: .headline)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size, weight: .medium))
        }
    }
}

// MARK: - Backdrop

/// Details' backdrop (`GameDetailScreen.qml:177-216`): `shell`, the game's art from 34 % of the
/// width to the edge, fading in over 260 ms, then a horizontal fade into `shell` on its left and a
/// fade at the bottom. Under Reduce Transparency the art is drawn at half strength.
struct ConsoleDetailsBackdrop: View {
    let game: CloudGame?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { proxy in
            let leading = (proxy.size.width * 0.34).rounded()
            let artSize = CGSize(width: proxy.size.width - leading, height: proxy.size.height)
            ZStack(alignment: .topLeading) {
                theme.shell
                if let url = game?.detailsArtworkUrl.flatMap(URL.init(string:)) {
                    CachedRemoteImage(url: url, targetPixelSize: Int(max(artSize.width, artSize.height) * 2)) { image in
                        OpenNOWFadeIn(duration: OpenNOWMotionToken.artFade.duration(reduceMotion: reduceMotion)) {
                            image.resizable().scaledToFill()
                        }
                    } placeholder: {
                        Color.clear
                    } failure: {
                        Color.clear
                    }
                    .frame(width: artSize.width, height: artSize.height)
                    .clipped()
                    .opacity(reduceTransparency ? 0.5 : 1)
                    .overlay {
                        LinearGradient(stops: [.init(color: theme.shell, location: 0),
                                               .init(color: theme.shell.opacity(0.55), location: 0.32),
                                               .init(color: theme.shell.opacity(0), location: 0.6)],
                                       startPoint: .leading, endPoint: .trailing)
                    }
                    .offset(x: leading)
                    .id(url)
                }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    LinearGradient(colors: [theme.shell.opacity(0), theme.shell.opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: proxy.size.height * 0.26)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Side sheets

/// Details' side sheets (`GameDetailScreen.qml:597-648`): PLAY ON / Choose a store with the
/// current store marked; LIBRARY / Library options with the ⋯ actions; and, a level under it, the
/// check before removing an added game. B goes back from the check, then closes.
struct ConsoleDetailsSheet: View {
    @ObservedObject var navigator: ConsoleFocusNavigator
    @ObservedObject var details: ConsoleDetailsModel
    /// After an added game is removed, the page goes too.
    let onRemoved: () -> Void

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let game = details.game, let sheet = details.sheet {
            VStack(alignment: .leading, spacing: metrics.isPad ? 18 : 12) {
                switch sheet {
                case .stores:
                    OpenNOWSideSheetHeader(eyebrow: "PLAY ON", title: "Choose a store", subtitle: game.title)
                    rows { storeRows }
                case .options:
                    OpenNOWSideSheetHeader(eyebrow: "LIBRARY", title: "Library options", subtitle: game.title)
                    rows { optionRows }
                case .confirmRemove:
                    OpenNOWSideSheetHeader(
                        eyebrow: "LIBRARY", title: "Remove Added Game?",
                        subtitle: "Remove \(game.title) from this account’s added games? This won’t change ownership in your game stores or end a cloud session.")
                    rows { removeRows }
                case .confirmLibraryRemoval:
                    OpenNOWSideSheetHeader(
                        eyebrow: "LIBRARY", title: "Remove from Library?",
                        subtitle: "Remove the \(details.currentOption(store: store).map { storeDisplayName($0.storefront) } ?? "") version of \(game.title) from your GeForce NOW library? You keep the game in your store.")
                    rows { libraryRemovalRows }
                case .streamSettings:
                    OpenNOWSideSheetHeader(eyebrow: String(localized: "THIS GAME"), title: String(localized: "Stream settings"),
                                           subtitle: game.title)
                    rows { streamSettingRows(game) }
                case .streamSetting(let field):
                    OpenNOWSideSheetHeader(eyebrow: String(localized: "STREAM SETTINGS"), title: field.title,
                                           subtitle: game.title)
                    rows { streamChoiceRows(game, field: field) }
                }
            }
        }
    }

    private func rows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 2) { content() }
    }

    @ViewBuilder
    private var storeRows: some View {
        let current = details.currentOption(store: store)
        ForEach(details.options(store: store)) { option in
            let isCurrent = option.id == current?.id
            row(ConsoleDetailsModel.storeChoiceFocusID(option), storeDisplayName(option.storefront),
                summary: details.ownership(option, store: store)?.label,
                accessory: isCurrent ? .value("Current") : .none, isSelected: isCurrent) {
                details.chooseStore(option)
            }
        }
    }

    @ViewBuilder
    private var optionRows: some View {
        ForEach(details.libraryOptions(store: store)) { option in
            row(option.focusID, option.title, summary: option.summary, systemImage: option.systemImage) {
                details.run(option, store: store, navigator: navigator) { openURL($0) }
            }
        }
    }

    @ViewBuilder
    private var removeRows: some View {
        row(ConsoleDetailsModel.removeCancelFocusID, "Cancel", systemImage: "xmark") {
            _ = details.back(navigator: navigator)
        }
        row(ConsoleDetailsModel.removeConfirmFocusID, "Remove from Added Games", systemImage: "minus.circle") {
            if details.confirmRemove(store: store) { onRemoved() }
        }
    }

    @ViewBuilder
    private var libraryRemovalRows: some View {
        row(ConsoleDetailsModel.removeCancelFocusID, "Cancel", systemImage: "xmark") {
            _ = details.back(navigator: navigator)
        }
        row(ConsoleDetailsModel.removeConfirmFocusID, "Remove from Library", systemImage: "minus.circle") {
            details.confirmLibraryRemoval(store: store)
        }
    }

    /// A row per setting with the game's value, or "Default · " the global one; then Reset.
    @ViewBuilder
    private func streamSettingRows(_ game: CloudGame) -> some View {
        let override = store.gameStreamOverride(for: game)
        let merged = store.streamSettings(for: game)
        ForEach(GameStreamSettingsField.allCases) { field in
            let value = field.valueLabel(merged)
            let isSet = field.isSet(in: override)
            row(ConsoleDetailsModel.streamFieldFocusID(field), field.title,
                summary: isSet ? String(localized: "Custom for this game") : nil,
                accessory: .value(isSet ? value : String(localized: "Default · \(value)"))) {
                details.openStreamSetting(field, store: store, navigator: navigator)
            }
        }
        if store.hasGameStreamOverride(for: game) {
            row(ConsoleDetailsModel.streamResetFocusID, String(localized: "Reset to defaults"),
                summary: String(localized: "Streams follow Settings → Streaming again"),
                systemImage: "arrow.counterclockwise") {
                details.resetStreamSettings(store: store)
            }
        }
    }

    /// The setting's choices, "Use default · " the global value first, the current one marked.
    @ViewBuilder
    private func streamChoiceRows(_ game: CloudGame, field: GameStreamSettingsField) -> some View {
        let choices = field.choices(override: store.gameStreamOverride(for: game), global: store.settings,
                                    membershipTier: store.streamMembershipTier)
        ForEach(choices) { choice in
            let id = ConsoleDetailsModel.streamChoiceFocusID(choice)
            let choose = { details.chooseStreamSetting(choice, field: field, store: store, navigator: navigator) }
            OpenNOWListRow(title: choice.isDefault ? String(localized: "Use default · \(choice.label)") : choice.label,
                           summary: choice.isEnabled ? nil : String(localized: "Unavailable"),
                           accessory: choice.isCurrent ? .value(String(localized: "Current")) : .none,
                           isSelected: choice.isCurrent, iconTint: .neutral, consoleFocus: navigator.focus(of: id),
                           action: choose)
                .disabled(!choice.isEnabled)
                .consoleFocusable(id: id, region: .sheet, enabled: choice.isEnabled, onActivate: choose)
        }
    }

    private func row(_ id: String, _ title: String, summary: String? = nil, systemImage: String? = nil,
                     accessory: OpenNOWListRow.Accessory = .none, isSelected: Bool = false,
                     action: @escaping () -> Void) -> some View {
        OpenNOWListRow(title: title, summary: summary, systemImage: systemImage, accessory: accessory,
                       isSelected: isSelected, iconTint: .neutral, consoleFocus: navigator.focus(of: id),
                       action: action)
            .consoleFocusable(id: id, region: .sheet, onActivate: action)
    }
}

// MARK: - Share

#if canImport(UIKit)
/// Library options' Share: the system share sheet over the console, as the touch ⋯ menu's
/// `ShareLink` shows it, presented from code so A can open it too.
@MainActor
enum ConsoleShareSheet {
    /// Returns whether the sheet went up; `completion` runs once it has gone.
    static func present(_ url: URL, completion: @escaping () -> Void) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
              var top = window.rootViewController else { return false }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in completion() }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return true
    }
}
#endif

private extension View {
    /// Adds `ConsoleDetailsView.revealFocus`'s target for `focusID` behind the view, 8 pt taller on
    /// each side so the 5 pt focus ring is scrolled into view with it. Layout is unchanged; a
    /// separate view because the item already carries its focus id.
    func detailsRevealTarget(_ focusID: String) -> some View {
        background {
            Color.clear
                .id(ConsoleDetailsView.revealID(focusID))
                .padding(.vertical, -8)
                .accessibilityHidden(true)
        }
    }
}
