import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Console metrics

/// Console sizes (§5.7, v1 Appendix A): the desktop's 1920 px console canvas scaled by 0.7 on
/// iPad and 0.5 on an iPhone in landscape. Text never goes below 11 pt and every target keeps a
/// 44 pt hit area, so a few values are raised above the straight scale.
struct ConsoleMetrics: Equatable {
    let isPad: Bool

    static let pad = ConsoleMetrics(isPad: true)
    static let phone = ConsoleMetrics(isPad: false)

    var scale: CGFloat { isPad ? 0.7 : 0.5 }
    /// Desktop's 64 px side margin.
    var margin: CGFloat { (64 * scale).rounded() }
    /// Desktop's 36 px from the top edge to the top bar.
    var topMargin: CGFloat { (36 * scale).rounded() }
    /// Desktop's 60 px from the bottom edge to the nav pill.
    var bottomMargin: CGFloat { (60 * scale).rounded() }
    /// The profile and status chips: desktop's 60 px, never under a 44 pt target.
    var chipHeight: CGFloat { max(OpenNOWSpacing.hitTarget, (60 * scale).rounded()) }
    var navPillHeight: CGFloat { isPad ? 52 : 44 }
    var squareTile: CGFloat { isPad ? 124 : 92 }
    var tilePitch: CGFloat { isPad ? 134 : 100 }
    var tileGap: CGFloat { tilePitch - squareTile }
    var wideTile: CGFloat { squareTile * 2 + tileGap }
    var rowMinHeight: CGFloat { isPad ? 60 : 48 }
    /// Library and Store posters (`PosterTile.qml` 156 × 234 in a 172 × 269 cell).
    var posterWidth: CGFloat { (156 * scale).rounded() }
    var posterHeight: CGFloat { (234 * scale).rounded() }
    var posterPitch: CGFloat { (172 * scale).rounded() }
    var posterRowPitch: CGFloat { (269 * scale).rounded() }
    var posterRadius: CGFloat { (22 * scale).rounded() }
    /// The search capsule and the Filter & sort pill: desktop's 60 px, never under a 44 pt target.
    var controlHeight: CGFloat { max(OpenNOWSpacing.hitTarget, (60 * scale).rounded()) }
    var glyphSize: CGFloat { isPad ? 22 : 18 }
    var hintTextSize: CGFloat { isPad ? 13 : 12 }
    var titleTextSize: CGFloat { isPad ? 16 : 14 }
    var sheetWidth: CGFloat { (760 * scale).rounded() }
    var sheetRadius: CGFloat { (40 * scale).rounded() }
    var sheetInset: CGFloat { (64 * scale).rounded() }

    /// Edge insets of the console canvas: each side is the console margin or the safe area,
    /// whichever is larger, so nothing sits under the Dynamic Island or the home indicator.
    func insets(safeArea: EdgeInsets) -> EdgeInsets {
        EdgeInsets(top: max(topMargin, safeArea.top),
                   leading: max(margin, safeArea.leading),
                   bottom: max(bottomMargin, safeArea.bottom),
                   trailing: max(margin, safeArea.trailing))
    }

    #if canImport(UIKit)
    @MainActor static var current: ConsoleMetrics {
        UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    }
    #endif
}

private struct ConsoleMetricsKey: EnvironmentKey {
    static let defaultValue = ConsoleMetrics.pad
}

extension EnvironmentValues {
    /// The console canvas sizes; `ConsoleShellView` sets them for the device.
    var openNowConsoleMetrics: ConsoleMetrics {
        get { self[ConsoleMetricsKey.self] }
        set { self[ConsoleMetricsKey.self] = newValue }
    }
}

// MARK: - Focus frame

/// Where controller focus is relative to an item. Parked is the item a page remembers while
/// focus sits elsewhere, such as on the nav pill (§5.3).
enum OpenNOWConsoleFocus: Equatable {
    case idle
    case focused
    case parked

    var isHighlighted: Bool { self != .idle }
}

/// The console focus frame (§1.5, `FocusFrame.qml`): an inner border of 3 pt `face` when focused,
/// 2 pt `face` 70 % when parked and 1 pt `seam` when idle, plus a 5 pt `focus` 45 % halo outside
/// it while focused. Draws over the content and takes no touches.
struct OpenNOWFocusFrame: ViewModifier {
    let radius: CGFloat
    let isFocused: Bool
    var isParked = false
    var showsIdleBorder = true

    @Environment(\.openNowTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                if isFocused && !isParked {
                    RoundedRectangle(cornerRadius: radius + 5, style: .continuous)
                        .strokeBorder(theme.focus.opacity(0.45), lineWidth: 5)
                        .padding(-5)
                }
                if isFocused || showsIdleBorder {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: isFocused ? (isParked ? 2 : 3) : 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var borderColor: Color {
        guard isFocused else { return contrast == .increased ? theme.seamStrong : theme.seam }
        return isParked ? theme.face.opacity(0.7) : theme.face
    }
}

extension View {
    /// The console focus frame (§1.5). `isParked` only matters while `isFocused` is true.
    func openNowFocusFrame(radius: CGFloat, isFocused: Bool, isParked: Bool = false) -> some View {
        modifier(OpenNOWFocusFrame(radius: radius, isFocused: isFocused, isParked: isParked))
    }

    func openNowFocusFrame(radius: CGFloat, focus: OpenNOWConsoleFocus, showsIdleBorder: Bool = true) -> some View {
        modifier(OpenNOWFocusFrame(radius: radius, isFocused: focus.isHighlighted, isParked: focus == .parked,
                                   showsIdleBorder: showsIdleBorder))
    }
}

// MARK: - Game tile

/// A console Home tile (§5.6, `GameTile.qml`): square or two columns wide, the game's art with
/// its store disc top-left, and a label block (store eyebrow and title) on a bottom scrim when
/// the tile is wide or highlighted. The dashed "Add a game" tile ends the grid. Focused tiles
/// grow to 1.04 over 90 ms and draw the focus frame; corners go from 18 (14 on iPhone) to 21.
struct OpenNOWGameTile: View {
    enum Kind {
        case game(CloudGame)
        case add
    }

    enum Size: String, CaseIterable {
        case square
        case wide
    }

    let kind: Kind
    var size: Size = .square
    var eyebrow: String?
    var focus: OpenNOWConsoleFocus = .idle
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAdd: Bool { if case .add = kind { return true } else { return false } }
    private var isWide: Bool { size == .wide && !isAdd }
    private var highlighted: Bool { focus.isHighlighted }
    private var radius: CGFloat { OpenNOWRadius.squareTile(isPad: metrics.isPad, focused: highlighted) }
    private var width: CGFloat { isWide ? metrics.wideTile : metrics.squareTile }

    /// The store the tile's disc and eyebrow name: the first store with a mark, else the platform.
    static func store(for game: CloudGame) -> String {
        OpenNOWPosterLauncher.launchers(for: game).first?.store ?? game.platform
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                switch kind {
                case .game(let game): gameFace(game)
                case .add: addFace
                }
            }
            .frame(width: width, height: metrics.squareTile)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .scaleEffect(focus == .focused && !reduceMotion ? 1.04 : 1)
        .animation(OpenNOWMotionToken.tileScale.animation(reduceMotion: reduceMotion), value: focus)
        // No zIndex, here or on the grid cell: it moves the focused tile to the end of the
        // VoiceOver order, and accessibilitySortPriority does not undo that. None is needed,
        // since the 1.04 scale plus the 5 pt halo stays in the console tile gap (a wide iPad
        // tile's halo reaches 0.4 pt under its neighbour).
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint(accessibilityDetail)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private var accessibilityTitle: String {
        switch kind {
        case .game(let game): return game.title
        case .add: return "Add a game"
        }
    }

    private var accessibilityDetail: String {
        guard case .game(let game) = kind else { return "Opens Library" }
        return eyebrow ?? storeDisplayName(Self.store(for: game))
    }

    @ViewBuilder
    private func gameFace(_ game: CloudGame) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let store = Self.store(for: game)
        let showsLabel = isWide || highlighted
        ZStack(alignment: .bottomLeading) {
            OpenNOWStoreMark.cartridge(for: store, theme: theme)
            GameArtworkView(game: game, iconSize: metrics.isPad ? 30 : 24, role: .details)
            LinearGradient(
                stops: [.init(color: .black.opacity(0), location: showsLabel ? 0.4 : 1),
                        .init(color: .black.opacity(showsLabel ? 0.82 : 0), location: 1)],
                startPoint: .top, endPoint: .bottom)
            if showsLabel {
                VStack(alignment: .leading, spacing: 1) {
                    Text(eyebrow ?? storeDisplayName(store))
                        .openNowOverline(11)
                        .foregroundStyle(theme.mediaMuted)
                    Text(game.title)
                        .font(OpenNOWFont.nunito(isWide ? 15 : 13, .black, relativeTo: .footnote))
                        .foregroundStyle(theme.mediaForeground)
                        .lineLimit(1)
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.horizontal, metrics.isPad ? 13 : 10)
                .padding(.bottom, metrics.isPad ? 11 : 8)
            }
        }
        .clipShape(shape)
        .overlay(alignment: .topLeading) {
            OpenNOWStoreDisc(store: store, size: metrics.isPad ? 22 : 18)
                .padding(highlighted ? 9 : 8)
        }
        .openNowFocusFrame(radius: radius, focus: focus)
    }

    private var addFace: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(theme.face.opacity(highlighted ? 0.08 : 0.02))
            shape.strokeBorder(highlighted ? theme.face : theme.label.opacity(0.38),
                               style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            VStack(spacing: metrics.isPad ? 8 : 5) {
                OpenNOWIcon(.plus, size: metrics.isPad ? 20 : 16, relativeTo: .footnote)
                Text("Add a game")
                    .font(OpenNOWFont.nunito(metrics.isPad ? 12 : 11, .extraBold, relativeTo: .footnote))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(theme.label)
            .padding(6)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .openNowFocusFrame(radius: radius, focus: focus, showsIdleBorder: false)
    }
}

/// A store's round disc (`ConsoleStoreMark.qml`): the cartridge colour with a 1 pt white 18 %
/// ring and the mark at 56 %, or the store's initial when it has no mark.
struct OpenNOWStoreDisc: View {
    let store: String
    var size: CGFloat = 22

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Circle()
            .fill(OpenNOWStoreMark.cartridge(for: store, theme: theme))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .overlay {
                if OpenNOWStoreMark.assetName(for: store) != nil {
                    StoreMark(store: store, size: (size * 0.56).rounded())
                } else {
                    Text(storeDisplayName(store).prefix(1).uppercased())
                        .font(OpenNOWFont.nunito(size * 0.42, .black, relativeTo: .caption2))
                        .dynamicTypeSize(.large)
                }
            }
            .foregroundStyle(theme.mediaForeground)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Poster

/// A console Library or Store poster (`PosterTile.qml`): the game's 2:3 art, the store marks on a
/// dark capsule bottom-left when given, the yellow pinned star top-right, and the title on a scrim
/// when asked for. Focused posters grow to 1.04 over 90 ms and draw the console focus frame.
struct OpenNOWConsolePoster: View {
    let game: CloudGame
    /// Store marks to show (the Store page does; Library does not, as on desktop).
    var stores: [String] = []
    var isPinned = false
    var showsTitle = false
    var focus: OpenNOWConsoleFocus = .idle
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What VoiceOver reads: "<title>, <store>, owned" plus "favourite" (§7).
    static func accessibilityLabel(_ game: CloudGame, isPinned: Bool) -> String {
        OpenNOWPosterCard.accessibilitySummary(game: game, launchers: OpenNOWPosterLauncher.launchers(for: game),
                                               isPinned: isPinned)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.posterRadius, style: .continuous)
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                OpenNOWStoreMark.cartridge(for: stores.first ?? OpenNOWGameTile.store(for: game), theme: theme)
                GameArtworkView(game: game, iconSize: metrics.isPad ? 28 : 22)
                if showsTitle || !stores.isEmpty {
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.6),
                                           .init(color: .black.opacity(0.82), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                VStack(alignment: .leading, spacing: metrics.isPad ? 6 : 4) {
                    if showsTitle {
                        Text(game.title)
                            .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 11, .black, relativeTo: .footnote))
                            .foregroundStyle(theme.mediaForeground)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                    }
                    if !stores.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(Array(stores.prefix(4)), id: \.self) { store in
                                OpenNOWStoreDisc(store: store, size: metrics.isPad ? 17 : 13)
                            }
                        }
                        .padding(3)
                        .background(Color.black.opacity(0.55), in: Capsule())
                    }
                }
                .padding(metrics.isPad ? 7 : 5)
            }
            .frame(width: metrics.posterWidth, height: metrics.posterHeight)
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                if isPinned {
                    OpenNOWPinnedBadge()
                        .scaleEffect(metrics.isPad ? 0.9 : 0.75)
                        .padding(metrics.isPad ? 5 : 3)
                }
            }
            .openNowFocusFrame(radius: metrics.posterRadius, focus: focus)
            .contentShape(shape)
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .scaleEffect(focus == .focused && !reduceMotion ? 1.04 : 1)
        .animation(OpenNOWMotionToken.tileScale.animation(reduceMotion: reduceMotion), value: focus)
        .accessibilityLabel(Self.accessibilityLabel(game, isPinned: isPinned))
        .accessibilityHint("Opens game details")
        .accessibilityAddTraits(focus.isHighlighted ? .isSelected : [])
    }
}

/// A store chip (`ConsoleStoreChip.qml`): the store's disc and name on a `raised` capsule.
/// Information only.
struct OpenNOWConsoleStoreChip: View {
    let store: String

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        HStack(spacing: 7) {
            OpenNOWStoreDisc(store: store, size: metrics.isPad ? 22 : 18)
            Text(storeDisplayName(store))
                .font(OpenNOWFont.nunito(metrics.isPad ? 13 : 12, .extraBold, relativeTo: .footnote))
                .foregroundStyle(theme.label)
                .lineLimit(1)
        }
        .padding(.leading, 4)
        .padding(.trailing, 11)
        .frame(height: metrics.isPad ? 32 : 28)
        .background(theme.raised, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(storeDisplayName(store))
    }
}

/// The stores a console poster or panel names for a game (`ConsoleStores.stores`): each store
/// with a mark, in launch-option order, else the game's platform.
enum OpenNOWConsoleStores {
    static func stores(for game: CloudGame) -> [String] {
        let marked = OpenNOWPosterLauncher.launchers(for: game).map(\.store)
        return marked.isEmpty ? [game.platform].filter { !$0.isEmpty } : marked
    }

    /// The store a game is owned on, by name, for "In your <store> library".
    static func ownedStore(_ game: CloudGame) -> String? {
        OpenNOWPosterLauncher.launchers(for: game).first(where: \.owned).map { storeDisplayName($0.store) }
    }

    /// "PUBLISHER · GENRE" (`LibraryScreen.qml` detail panel), or nil when neither is known.
    static func publisherLine(_ game: CloudGame) -> String? {
        let genre = game.genre.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [game.publisher ?? game.developer, genre.isEmpty || genre == "Cloud Game" ? nil : genre]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Side sheet

enum OpenNOWSideSheetSide {
    case leading
    case trailing
}

/// The console side sheet (`ConsoleSheetFrame.qml`): a full-height panel that slides 48 pt in
/// from the trailing (or leading) edge over a `sheetScrim`, in 200 ms and out in 160 ms, with no
/// travel or duration under Reduce Motion. The panel is `shell` lifted with white (72 % in light,
/// 3 % in dark) with a seam; an optional tone colour draws a 4 pt stripe on its inner edge.
/// The content scrolls when it is taller than the panel, following console focus, and an optional
/// footer stays pinned under it. Tapping the scrim, B (through the console focus navigator) or the
/// VoiceOver escape gesture closes it. A sheet with levels (Filter & sort's sections and options)
/// passes `onBack`: B and the escape gesture call it first and close the sheet only when it
/// returns false, at the top level.
struct OpenNOWSideSheet<SheetContent: View, Footer: View>: ViewModifier {
    typealias Side = OpenNOWSideSheetSide

    @Binding var isPresented: Bool
    var side: Side = .trailing
    var tone: Color?
    var onBack: (() -> Bool)?
    @ViewBuilder let sheetContent: () -> SheetContent
    @ViewBuilder let footer: () -> Footer

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowConsoleMetrics) private var metrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.consoleFocusNavigator) private var navigator
    @State private var dismissToken: UUID?

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { proxy in
                ZStack(alignment: side == .trailing ? .trailing : .leading) {
                    if isPresented {
                        theme.sheetScrim
                            .contentShape(Rectangle())
                            .onTapGesture { isPresented = false }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        panel(safe: proxy.safeAreaInsets, available: proxy.size.width)
                            .transition(.offset(x: reduceMotion ? 0 : (side == .trailing ? 48 : -48))
                                .combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: side == .trailing ? .trailing : .leading)
                // The scrim and panel run to the screen edges; the panel's content keeps clear of
                // the safe area the reader measured.
                .ignoresSafeArea()
                .animation((isPresented ? OpenNOWMotionToken.sheetIn : .sheetOut).animation(reduceMotion: reduceMotion),
                           value: isPresented)
            }
        }
        .onAppear { syncDismiss(isPresented) }
        .onChangeCompat(of: isPresented) { presented in
            navigator?.sheetPresentationChanged(presented)
            syncDismiss(presented)
        }
        .onDisappear { syncDismiss(false) }
    }

    /// While open, B closes the sheet.
    private func syncDismiss(_ presented: Bool) {
        if let dismissToken {
            navigator?.clearSheetDismiss(token: dismissToken)
            self.dismissToken = nil
        }
        if presented, let navigator {
            let binding = $isPresented
            let back = onBack
            dismissToken = navigator.setSheetDismiss {
                if back?() == true { return }
                binding.wrappedValue = false
            }
        }
    }

    private func panel(safe: EdgeInsets, available: CGFloat) -> some View {
        let width = min(metrics.sheetWidth, available * 0.6)
        let edgeInset = (72 * metrics.scale).rounded()
        let fill = theme.shell
        let lift = Color.white.opacity(colorScheme == .light ? 0.72 : 0.03)
        let shape = RoundedRectangle(cornerRadius: metrics.sheetRadius, style: .continuous)
        let inner = side == .trailing ? Edge.Set.leading : .trailing
        let outer = side == .trailing ? Edge.Set.trailing : .leading
        let outerInset = edgeInset + (side == .trailing ? safe.trailing : safe.leading)
        return VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    sheetContent()
                        .padding(.top, (72 * metrics.scale).rounded() + safe.top)
                        .padding(.bottom, 12)
                        .padding(inner, metrics.sheetInset)
                        .padding(outer, outerInset)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .consoleScrollFollowsFocus(navigator, region: .sheet, scroller: scroller)
            }
            footer()
                .padding(inner, metrics.sheetInset)
                .padding(outer, outerInset)
                .padding(.bottom, (56 * metrics.scale).rounded() + safe.bottom)
        }
        .frame(width: width + (side == .trailing ? safe.trailing : safe.leading))
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            ZStack(alignment: side == .trailing ? .trailing : .leading) {
                shape.fill(fill).overlay(shape.fill(lift))
                shape.strokeBorder(theme.seam, lineWidth: 1)
                // The edge side is square: the panel runs off the screen there.
                Rectangle().fill(fill).overlay(Rectangle().fill(lift))
                    .frame(width: metrics.sheetRadius + 2)
            }
            .overlay(alignment: side == .trailing ? .topLeading : .topTrailing) {
                if let tone {
                    Capsule().fill(tone)
                        .frame(width: 4, height: (160 * metrics.scale).rounded())
                        .padding(.top, (120 * metrics.scale).rounded())
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) {
            if onBack?() == true { return }
            isPresented = false
        }
    }
}

extension View {
    /// Presents a console side sheet over this view (§5.5 Edit Home tile, the Filter & sort and
    /// Library options sheets).
    func openNowSideSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        side: OpenNOWSideSheetSide = .trailing,
        tone: Color? = nil,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(OpenNOWSideSheet(isPresented: isPresented, side: side, tone: tone,
                                  sheetContent: content, footer: { EmptyView() }))
    }

    /// A console side sheet with a footer pinned under its scrolling content. `onBack`, when
    /// given, handles B and the escape gesture first (a level back), and the sheet closes only
    /// when it returns false.
    func openNowSideSheet<SheetContent: View, Footer: View>(
        isPresented: Binding<Bool>,
        side: OpenNOWSideSheetSide = .trailing,
        tone: Color? = nil,
        onBack: (() -> Bool)? = nil,
        @ViewBuilder content: @escaping () -> SheetContent,
        @ViewBuilder footer: @escaping () -> Footer
    ) -> some View {
        modifier(OpenNOWSideSheet(isPresented: isPresented, side: side, tone: tone, onBack: onBack,
                                  sheetContent: content, footer: footer))
    }
}

/// A side sheet's heading: Plex overline, Nunito Black title and an optional `textMuted` line,
/// as `HomeTileMenu.qml` draws "HOME / Edit Home tile / <Game> · Home position N".
struct OpenNOWSideSheetHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String?

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow)
                .openNowOverline()
                .foregroundStyle(theme.textMuted)
            Text(title)
                .font(.openNow.sheetTitle)
                .tracking(OpenNOWTracking.sheetTitle)
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Coloured icon square

/// The console's coloured 32 pt icon squares (§5.6, `SettingsScreen.qml:35-43`), each with the
/// glyph ink that reads on it.
enum OpenNOWIconTint: CaseIterable {
    case violet
    case focus
    case mint
    case face
    case yellow
    case advanced
    case neutral

    func fill(_ theme: OpenNOWTheme) -> Color {
        switch self {
        case .violet: return theme.violet
        case .focus: return theme.focus
        case .mint: return theme.mint
        case .face: return theme.face
        case .yellow: return theme.yellow
        case .advanced: return theme.cartOther
        case .neutral: return theme.raisedStrong
        }
    }

    func ink(_ theme: OpenNOWTheme) -> Color {
        switch self {
        // The light constants keep dark ink in both appearances, as the avatar does.
        case .violet, .mint, .yellow: return theme.dark.faceText.color
        case .focus: return theme.focusText
        case .face: return theme.faceText
        case .advanced: return theme.mediaForeground
        case .neutral: return theme.label
        }
    }
}
