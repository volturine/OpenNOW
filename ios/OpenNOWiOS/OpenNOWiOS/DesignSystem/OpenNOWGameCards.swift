import SwiftUI

// MARK: - Poster metrics

enum OpenNOWPosterMetrics {
    /// Poster art is 2:3, as on desktop.
    static let aspectRatio: CGFloat = 2.0 / 3.0

    /// Shelf poster width (§2): 112 pt on iPhone, 132 pt on regular width, then the existing
    /// Compact Cards and Card Size settings.
    static func shelfWidth(regular: Bool, compact: Bool, scale: Double) -> CGFloat {
        let base: CGFloat = regular ? 132 : 112
        let clampedScale = CGFloat(min(max(scale, 0.75), 1.4))
        return (base * (compact ? 0.88 : 1) * clampedScale).rounded()
    }

    /// Poster grid columns (§4.4, §6.2): three on an iPhone in portrait, adaptive 104–132 pt in
    /// landscape (compact height) and from 132 pt on regular width. `scale` grows or shrinks
    /// the posters from there, so 1 is the spec's grid; at 1.4 a portrait phone shows two
    /// columns and at 0.75 four.
    static func gridColumns(horizontal: UserInterfaceSizeClass?, vertical: UserInterfaceSizeClass?,
                            spacing: CGFloat, scale: CGFloat = 1) -> [GridItem] {
        if vertical == .compact {
            return [GridItem(.adaptive(minimum: 104 * scale, maximum: 132 * scale), spacing: spacing, alignment: .top)]
        }
        if horizontal == .regular {
            return [GridItem(.adaptive(minimum: 132 * scale, maximum: 176 * scale), spacing: spacing, alignment: .top)]
        }
        let count = min(5, max(2, Int((3 / scale).rounded())))
        return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
    }

    /// The Compact Cards and Card Size settings as a grid scale, 1 at their defaults (compact
    /// on, size 1), which is the grid the spec draws.
    static func gridScale(compact: Bool, scale: Double) -> CGFloat {
        let clampedScale = CGFloat(min(max(scale, 0.75), 1.4))
        return (compact ? 1 : 1 / 0.88) * clampedScale
    }
}

/// Fixed colours drawn over artwork, the same in both appearances (`DesktopGameLabels.qml`).
private enum OpenNOWPosterInk {
    /// `#0B0F1A` at 85 %, the launcher pill and badge ground.
    static let pill = OpenNOWThemeColor(0x0B0F1A, alpha: 0.85).color
    static let pillBorder = OpenNOWThemeColor(0xFFFFFF, alpha: 0.14).color
    static let ring = OpenNOWThemeColor(0x0B0F1A).color
}

// MARK: - Launchers

/// One store a game launches from, as the poster's launcher pill shows it.
struct OpenNOWPosterLauncher: Equatable, Identifiable {
    let store: String
    let owned: Bool

    var id: String { store.uppercased() }

    /// Each store with an imported mark, once, in launch-option order; owned when any of that
    /// store's options is in the user's library. Stores without a mark are left out, as desktop
    /// leaves out stores without an icon.
    static func launchers(for game: CloudGame) -> [OpenNOWPosterLauncher] {
        var order: [String] = []
        var owned: [String: Bool] = [:]
        var names: [String: String] = [:]
        for option in game.launchOptions {
            let key = option.storefront.uppercased()
            guard !key.isEmpty, key != "AUTO", OpenNOWStoreMark.assetName(for: option.storefront) != nil else { continue }
            if names[key] == nil {
                order.append(key)
                names[key] = option.storefront
            }
            owned[key] = (owned[key] ?? false) || option.isOwned
        }
        return order.map { OpenNOWPosterLauncher(store: names[$0] ?? $0, owned: owned[$0] ?? false) }
    }
}

/// The bottom-left pill: up to three 12 pt store marks, each with a green dot when owned, then
/// "+N" for the rest (`DesktopGameLabels.qml`).
struct OpenNOWLauncherPill: View {
    let launchers: [OpenNOWPosterLauncher]
    var maximum = 3

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        let shown = Array(launchers.prefix(maximum))
        HStack(spacing: 6) {
            ForEach(shown) { launcher in
                StoreMark(store: launcher.store, size: 12)
                    .foregroundStyle(theme.mediaForeground)
                    .opacity(launcher.owned ? 1 : 0.5)
                    .overlay(alignment: .bottomTrailing) {
                        if launcher.owned {
                            Circle()
                                .fill(theme.green)
                                .overlay(Circle().strokeBorder(OpenNOWPosterInk.ring, lineWidth: 1))
                                .frame(width: 6, height: 6)
                                .offset(x: 3, y: 3)
                        }
                    }
            }
            if launchers.count > shown.count {
                Text(verbatim: "+\(launchers.count - shown.count)")
                    .font(OpenNOWFont.mono(11, relativeTo: .caption2))
                    .foregroundStyle(theme.mediaForeground.opacity(0.8))
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(OpenNOWPosterInk.pill, in: RoundedRectangle(cornerRadius: OpenNOWRadius.badge, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: OpenNOWRadius.badge, style: .continuous)
            .strokeBorder(OpenNOWPosterInk.pillBorder, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// The yellow star disc a pinned poster shows when Settings › Favourite badge is on.
struct OpenNOWPinnedBadge: View {
    @Environment(\.openNowTheme) private var theme

    var body: some View {
        OpenNOWIcon(.star, size: 12, relativeTo: .caption2)
            .foregroundStyle(OpenNOWPosterInk.ring)
            .frame(width: 22, height: 22)
            .background(theme.yellow, in: Circle())
            .dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityHidden(true)
    }
}

// MARK: - Poster art

/// The poster's drawing (§2 `OpenNOWPosterCard`): 2:3 art at radius 12, a 1 pt seam ring 2 pt
/// outside it (2 pt `focus` when highlighted), an optional title on a bottom scrim, the launcher
/// pill bottom-left and the pinned star top-right. Takes no touches of its own.
struct OpenNOWPosterArt: View {
    let game: CloudGame
    var showsTitle = true
    var launchers: [OpenNOWPosterLauncher] = []
    var showsPinnedStar = false
    var isHighlighted = false

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            Color.black
            GameArtworkView(game: game, iconSize: 34)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsTitle {
                LinearGradient(
                    stops: [.init(color: .black.opacity(0), location: 0.42),
                            .init(color: .black.opacity(0.82), location: 1)],
                    startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }

            if showsTitle || !launchers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if showsTitle {
                        Text(game.title)
                            .font(.openNow.posterTitle)
                            .foregroundStyle(theme.mediaForeground)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .minimumScaleFactor(0.85)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                    if !launchers.isEmpty {
                        OpenNOWLauncherPill(launchers: launchers)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .aspectRatio(OpenNOWPosterMetrics.aspectRatio, contentMode: .fit)
        .clipShape(shape)
        .overlay(alignment: .topTrailing) {
            if showsPinnedStar {
                OpenNOWPinnedBadge().padding(6)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: OpenNOWRadius.tile + 2, style: .continuous)
                .strokeBorder(isHighlighted ? theme.focus : theme.seam, lineWidth: isHighlighted ? 2 : 1)
                .padding(-2)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Poster card

/// An extra long-press action a caller adds after the standard ones.
struct OpenNOWPosterAction: Identifiable {
    let title: String
    let systemImage: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var id: String { title }
}

/// A game poster (§2, §6.1). Tapping opens details; there is **no inline play button**. The
/// long-press menu offers Play, Add to favourites / Remove from favourites and Choose Launcher; VoiceOver gets
/// the same actions as custom actions. Hover (iPad pointer) and keyboard or controller focus draw
/// the 2 pt focus ring and scale to 1.025.
struct OpenNOWPosterCard: View {
    let game: CloudGame
    var showsTitle = true
    var showsLaunchers = true
    var isPinned = false
    var showsPinnedBadge = false
    var canPlay = true
    /// For `--opennow-zoom-qa-<source>` in debug builds.
    var qaSource = "grid"
    let onOpen: () -> Void
    var onPlay: (() -> Void)? = nil
    var onTogglePin: (() -> Void)? = nil
    var onChooseLauncher: (() -> Void)? = nil
    var extraActions: [OpenNOWPosterAction] = []
    var onFocusChange: ((Bool) -> Void)? = nil

    @Environment(\.gameDetailsTransition) private var detailsTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailsSourceID = UUID()
    @FocusState private var isFocused: Bool
    @State private var isLegacyFocused = false
    @State private var isHovering = false

    private var isHighlighted: Bool { isFocused || isLegacyFocused || isHovering }
    private var launchers: [OpenNOWPosterLauncher] { OpenNOWPosterLauncher.launchers(for: game) }
    private var playAvailable: Bool { canPlay && onPlay != nil }
    private var offersLauncherChoice: Bool { playAvailable && onChooseLauncher != nil && game.launchOptions.count > 1 }

    /// "<title>, <store>, owned" plus "favourite" (§7).
    static func accessibilitySummary(game: CloudGame, launchers: [OpenNOWPosterLauncher], isPinned: Bool) -> String {
        var parts = [game.title]
        parts += launchers.map { $0.owned ? "\(storeDisplayName($0.store)), owned" : storeDisplayName($0.store) }
        if isPinned { parts.append("favourite") }
        return parts.joined(separator: ", ")
    }

    private func open() {
        Haptics.light()
        detailsTransition?.selectSource(GameDetailsTransitionOrigin(
            sourceID: detailsSourceID, gameKey: catalogStableGameKey(game)
        ))
        onOpen()
    }

    private func play() {
        guard playAvailable, let onPlay else { return }
        Haptics.medium()
        onPlay()
    }

    private func togglePin() {
        guard let onTogglePin else { return }
        Haptics.light()
        onTogglePin()
    }

    var body: some View {
        Button(action: open) {
            OpenNOWPosterArt(
                game: game,
                showsTitle: showsTitle,
                launchers: showsLaunchers ? launchers : [],
                showsPinnedStar: showsPinnedBadge && isPinned,
                isHighlighted: isHighlighted
            )
            .contentShape(RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
            .gameDetailsArtworkSource(id: detailsSourceID, cornerRadius: OpenNOWRadius.tile)
        }
        .buttonStyle(OpenNOWPosterButtonStyle())
        .controllerFocusableCompat(fallbackActivation: open, onLegacyFocusChange: { isLegacyFocused = $0 })
        .focused($isFocused)
        .onHover { isHovering = $0 }
        .scaleEffect(isHighlighted && !reduceMotion ? 1.025 : 1)
        .animation(OpenNOWMotionToken.focus.animation(reduceMotion: reduceMotion), value: isHighlighted)
        .zIndex(isHighlighted ? 2 : 0)
        .contextMenu { menuItems }
        .accessibilityLabel(Self.accessibilitySummary(game: game, launchers: launchers, isPinned: isPinned))
        .accessibilityHint("Opens game details")
        .accessibilityActions { accessibilityItems }
        .onChangeCompat(of: isFocused || isLegacyFocused) { onFocusChange?($0) }
        .onDisappear { onFocusChange?(false) }
        #if DEBUG
        .gameDetailsVisualQA(game: game, source: qaSource, activate: open)
        #endif
    }

    @ViewBuilder
    private var menuItems: some View {
        if playAvailable {
            Button(action: play) { Label("Play", systemImage: "play.fill") }
        }
        if onTogglePin != nil {
            Button(action: togglePin) {
                Label(isPinned ? "Remove from favourites" : "Add to favourites", systemImage: isPinned ? "star.slash" : "star")
            }
        }
        if offersLauncherChoice, let onChooseLauncher {
            Button(action: onChooseLauncher) { Label("Choose Launcher", systemImage: "rectangle.stack") }
        }
        ForEach(extraActions) { item in
            Button(role: item.role, action: item.action) { Label(item.title, systemImage: item.systemImage) }
        }
    }

    @ViewBuilder
    private var accessibilityItems: some View {
        if playAvailable {
            Button("Play", action: play)
        }
        if onTogglePin != nil {
            Button(isPinned ? "Remove from favourites" : "Add to favourites", action: togglePin)
        }
        if offersLauncherChoice, let onChooseLauncher {
            Button("Choose Launcher", action: onChooseLauncher)
        }
        ForEach(extraActions) { item in
            Button(item.title, action: item.action)
        }
    }
}

/// The 0.985 press scale; the poster draws its own ring.
private struct OpenNOWPosterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration)
    }

    private struct PressBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .animation(OpenNOWMotionToken.quick.animation(reduceMotion: reduceMotion), value: configuration.isPressed)
        }
    }
}

// MARK: - Skeleton

/// A poster that has not loaded yet: `raised` with a seam and two bars (`DesktopPosterSkeleton`).
struct OpenNOWPosterSkeleton: View {
    @Environment(\.openNowTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
        shape
            .fill(theme.raised)
            .overlay(shape.strokeBorder(theme.seam, lineWidth: 1))
            .overlay(alignment: .bottomLeading) {
                GeometryReader { proxy in
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().fill(theme.raisedStrong).frame(width: proxy.size.width * 0.78, height: 8)
                        Capsule().fill(theme.raised).frame(width: proxy.size.width * 0.42, height: 7)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .padding(10)
            }
            .aspectRatio(OpenNOWPosterMetrics.aspectRatio, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

// MARK: - Shelf

/// A titled horizontal rail of posters (§2): `shelfHeading` with a trailing "See all ›" link
/// (`small`, `textMuted`, 44 pt hit), then the posters with a 12 pt gap (14 on regular width).
/// The rail scrolls edge to edge; `gutter` insets the heading and the first and last poster.
struct OpenNOWShelf<Content: View, Accessory: View>: View {
    let title: String
    var seeAllLabel = "See all"
    var gutter: CGFloat = OpenNOWSpacing.gutter(.compact)
    var spacing: CGFloat = OpenNOWSpacing.shelfGap(.compact)
    var onSeeAll: (() -> Void)?
    let accessory: Accessory
    let content: Content

    @Environment(\.openNowTheme) private var theme

    init(_ title: String, seeAllLabel: String = "See all", gutter: CGFloat = OpenNOWSpacing.gutter(.compact),
         spacing: CGFloat = OpenNOWSpacing.shelfGap(.compact), onSeeAll: (() -> Void)? = nil,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.seeAllLabel = seeAllLabel
        self.gutter = gutter
        self.spacing = spacing
        self.onSeeAll = onSeeAll
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.openNow.shelfHeading)
                    .foregroundStyle(theme.label)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                accessory
                if let onSeeAll {
                    Button(action: onSeeAll) {
                        Text(verbatim: "\(seeAllLabel) ›")
                            .font(.openNow.small)
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: OpenNOWSpacing.hitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .openNowInteractive(RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous))
                    .fixedSize()
                    .accessibilityLabel("\(seeAllLabel), \(title)")
                    .accessibilityHint("Opens Library")
                }
            }
            .padding(.horizontal, gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    content
                }
                .padding(.horizontal, gutter)
                // Room for the 2 pt ring outset and the 1.025 focus scale.
                .padding(.vertical, 6)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }
}

extension OpenNOWShelf where Accessory == EmptyView {
    init(_ title: String, seeAllLabel: String = "See all", gutter: CGFloat = OpenNOWSpacing.gutter(.compact),
         spacing: CGFloat = OpenNOWSpacing.shelfGap(.compact), onSeeAll: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title, seeAllLabel: seeAllLabel, gutter: gutter, spacing: spacing, onSeeAll: onSeeAll,
                  accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Hero carousel

/// The wide "New on GeForce NOW" carousel (§2, §6.1), restyled from `ComingNextCarousel`: one
/// game per page at radius 22, overline (label · store · genre), `heroTitle`, a primary Play and
/// a secondary Details, and `mediaForeground` progress dots. Pages advance every six seconds
/// unless paused, focused, under Reduce Motion or with VoiceOver running.
struct OpenNOWHeroCarousel: View {
    private let advanceInterval: TimeInterval = OpenNOWMotion.carouselAdvanceSeconds

    let label: String
    let games: [CloudGame]
    var isPaused = false
    var height: CGFloat = 236
    let canPlay: (CloudGame) -> Bool
    let onPlay: (CloudGame) -> Void
    let onOpenDetails: (CloudGame) -> Void

    /// Vertical padding of the compact (landscape iPhone) row.
    static let compactVerticalPadding: CGFloat = 12

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .headline) private var primaryButtonHeight: CGFloat = 52
    @State private var selectedPage = 0
    @State private var pageProgress: CGFloat = 0
    @State private var focusedGameID: String?
    @State private var voiceOverRunning = false

    private var gameIDs: [String] { games.map(\.id) }

    private var shouldAutoAdvance: Bool {
        games.count > 1 && !isPaused && focusedGameID == nil && scenePhase == .active
            && !reduceMotion && !voiceOverRunning
    }

    /// The requested height, except that a compact-height hero never gets shorter than its row
    /// of Play / Details plus padding and the 44 pt page dots above it, so large Dynamic Type
    /// sizes are not clipped. At default sizes that is 108 pt, under the landscape cap.
    private var resolvedHeight: CGFloat {
        guard verticalSizeClass == .compact else { return height }
        let dots: CGFloat = games.count > 1 ? OpenNOWSpacing.hitTarget : Self.compactVerticalPadding
        return max(height, max(52, primaryButtonHeight) + Self.compactVerticalPadding + dots)
    }

    private var autoAdvanceID: String {
        [gameIDs.joined(separator: "|"), String(selectedPage), String(shouldAutoAdvance)].joined(separator: "#")
    }

    var body: some View {
        TabView(selection: $selectedPage) {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                OpenNOWHeroTile(
                    label: label,
                    game: game,
                    canPlay: canPlay(game),
                    onPlay: { onPlay(game) },
                    onOpenDetails: { onOpenDetails(game) },
                    onFocusChange: { focused in
                        if focused {
                            focusedGameID = game.id
                        } else if focusedGameID == game.id {
                            focusedGameID = nil
                        }
                    }
                )
                .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: resolvedHeight)
        .overlay(alignment: .topTrailing) {
            if games.count > 1 {
                pageIndicator.padding(.trailing, 8)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .onAppear {
            voiceOverRunning = UIAccessibility.isVoiceOverRunning
            normalizeSelectedPage()
        }
        .onChangeCompat(of: gameIDs) { _ in normalizeSelectedPage() }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOverRunning = UIAccessibility.isVoiceOverRunning
        }
        .task(id: autoAdvanceID) {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--opennow-hero-half-progress-preview") {
                pageProgress = 0.5
                return
            }
            #endif
            // Each new page or pause state starts a fresh, visible countdown.
            withTransaction(Transaction(animation: nil)) {
                pageProgress = shouldAutoAdvance ? 0 : 1
            }
            guard shouldAutoAdvance else { return }
            await Task.yield()
            guard !Task.isCancelled, shouldAutoAdvance else { return }
            withAnimation(.linear(duration: advanceInterval)) { pageProgress = 1 }
            do {
                try await Task.sleep(for: .seconds(advanceInterval))
            } catch {
                return
            }
            guard !Task.isCancelled, shouldAutoAdvance, !games.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.32)) {
                selectedPage = (selectedPage + 1) % games.count
            }
        }
    }

    /// One 44 pt control rather than a row of 6 pt targets: a tap moves to the next page, and
    /// VoiceOver adjusts it like a stepper. Swiping the art also pages.
    private var pageIndicator: some View {
        Button(action: { selectPage((selectedPage + 1) % max(games.count, 1)) }) {
            HStack(spacing: 5) {
                ForEach(games.indices, id: \.self) { index in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.35))
                        if index == selectedPage {
                            HeroPageProgressFill(progress: pageProgress).fill(Color.white)
                        }
                    }
                    .frame(width: index == selectedPage ? 22 : 6, height: 6)
                }
            }
            .animation(reduceMotion ? nil : OpenNOWMotion.standard, value: selectedPage)
            .padding(.horizontal, 10)
            .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controllerFocusableCompat(fallbackActivation: { selectPage((selectedPage + 1) % max(games.count, 1)) })
        .accessibilityLabel("Featured games, page \(selectedPage + 1) of \(games.count)")
        .accessibilityValue(games.indices.contains(selectedPage) ? games[selectedPage].title : "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selectPage(min(selectedPage + 1, games.count - 1))
            case .decrement: selectPage(max(selectedPage - 1, 0))
            @unknown default: break
            }
        }
    }

    private func normalizeSelectedPage() {
        guard !games.isEmpty else {
            selectedPage = 0
            return
        }
        selectedPage = min(max(selectedPage, 0), games.count - 1)
    }

    private func selectPage(_ index: Int) {
        withAnimation(reduceMotion ? nil : OpenNOWMotion.standard) {
            selectedPage = index
        }
    }
}

/// One hero page. Always drawn with dark tokens, because its text sits on darkened artwork.
private struct OpenNOWHeroTile: View {
    let label: String
    let game: CloudGame
    let canPlay: Bool
    let onPlay: () -> Void
    let onOpenDetails: () -> Void
    let onFocusChange: (Bool) -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.gameDetailsTransition) private var detailsTransition
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var detailsSourceID = UUID()
    @FocusState private var focusedButton: Int?
    @State private var legacyFocusedButton: Int?

    private var overline: String {
        let store = gameResolvedStores(game: game).first.map(storeDisplayName)
        let genre = game.genre.trimmingCharacters(in: .whitespacesAndNewlines)
        return ([label, store, genre.isEmpty || genre == "Cloud Game" ? nil : genre] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func openDetails() {
        Haptics.light()
        detailsTransition?.selectSource(GameDetailsTransitionOrigin(
            sourceID: detailsSourceID, gameKey: catalogStableGameKey(game)
        ))
        onOpenDetails()
    }

    private func play() {
        guard canPlay else { return }
        Haptics.medium()
        onPlay()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            GameArtworkView(game: game, iconSize: 54, role: .details)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gameDetailsArtworkSource(id: detailsSourceID, cornerRadius: 22)
                .accessibilityHidden(true)

            LinearGradient(
                stops: [.init(color: .black.opacity(0), location: 0.15),
                        .init(color: .black.opacity(0.45), location: 0.5),
                        .init(color: .black.opacity(0.88), location: 1)],
                startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)

            if verticalSizeClass == .compact {
                compactContent
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(overline)
                        .openNowOverline()
                        .foregroundStyle(theme.mediaMuted)
                        .truncationMode(.tail)
                    title(lineLimit: 2)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { buttons }
                        VStack(alignment: .leading, spacing: 8) { buttons }
                    }
                    .padding(.top, 4)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.seam, lineWidth: 1).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .onChangeCompat(of: focusedButton != nil || legacyFocusedButton != nil) { onFocusChange($0) }
        .onDisappear { onFocusChange(false) }
        #if DEBUG
        .gameDetailsVisualQA(game: game, source: "hero", activate: openDetails)
        #endif
    }

    private func title(lineLimit: Int) -> some View {
        Text(game.title)
            .font(.openNow.heroTitle)
            .tracking(OpenNOWTracking.heroTitle)
            .foregroundStyle(theme.mediaForeground)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }

    /// Landscape iPhone (compact height, §4.4): the hero is capped at 55 % of the page above the
    /// pill, 132 pt on an iPhone 17 Pro, so the title sits beside Play / Details on one row and the overline is
    /// dropped. The carousel's own label still names the section for VoiceOver.
    private var compactContent: some View {
        HStack(alignment: .center, spacing: 12) {
            title(lineLimit: 1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) { buttons }
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, OpenNOWHeroCarousel.compactVerticalPadding)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: play) {
            Label { Text("Play") } icon: { OpenNOWIcon(.play, size: 18, relativeTo: .headline) }
        }
        .buttonStyle(.openNowPrimary)
        .disabled(!canPlay)
        .controllerFocusableCompat(fallbackActivation: play, onLegacyFocusChange: { legacyFocus(0, $0) })
        .focused($focusedButton, equals: 0)
        .accessibilityLabel("Play \(game.title)")

        Button("Details", action: openDetails)
            .buttonStyle(.openNowSecondary)
            .controllerFocusableCompat(fallbackActivation: openDetails, onLegacyFocusChange: { legacyFocus(1, $0) })
            .focused($focusedButton, equals: 1)
            .accessibilityLabel("Details for \(game.title)")
    }

    private func legacyFocus(_ index: Int, _ focused: Bool) {
        if focused {
            legacyFocusedButton = index
        } else if legacyFocusedButton == index {
            legacyFocusedButton = nil
        }
    }
}
