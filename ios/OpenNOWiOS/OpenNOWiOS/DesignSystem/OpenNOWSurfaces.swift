import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Shell mode and shared component plumbing

/// Which component family a subtree draws. Touch is the default; console mode arrives in Phase 3.
enum OpenNOWShellMode: Equatable {
    case touch
    case console
}

/// Pins an interaction state for every component in a subtree, so the debug gallery can show
/// pressed, focused and hovered looks without a finger on the glass. Nil everywhere else.
enum OpenNOWInteractionPreview: Equatable {
    case pressed
    case focused
    case hovered
}

private struct OpenNOWShellModeKey: EnvironmentKey {
    static let defaultValue = OpenNOWShellMode.touch
}

private struct OpenNOWInteractionPreviewKey: EnvironmentKey {
    static let defaultValue: OpenNOWInteractionPreview? = nil
}

extension EnvironmentValues {
    var openNowShellMode: OpenNOWShellMode {
        get { self[OpenNOWShellModeKey.self] }
        set { self[OpenNOWShellModeKey.self] = newValue }
    }

    var openNowInteractionPreview: OpenNOWInteractionPreview? {
        get { self[OpenNOWInteractionPreviewKey.self] }
        set { self[OpenNOWInteractionPreviewKey.self] = newValue }
    }
}

extension OpenNOWThemeTokens {
    /// The selected chip's border: `seam` × 1.7, as desktop draws it.
    var seamStrong: OpenNOWThemeColor { seam.opacity(min(1, seam.alpha * 1.7)) }
}

/// Hover (iPad pointer), keyboard focus and the press scale every touch control shares.
/// Focus is a 2 pt `focus` ring at a 2 pt outset (§1.5); press is a 0.985 scale with no motion
/// under Reduce Motion.
struct OpenNOWInteractiveSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var isPressed = false
    var showsHover = true

    @Environment(\.openNowTheme) private var theme
    @Environment(\.isFocused) private var isFocused
    @Environment(\.openNowInteractionPreview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    func body(content: Content) -> some View {
        let pressed = isPressed || preview == .pressed
        let focused = isFocused || preview == .focused
        let hovering = showsHover && (isHovering || preview == .hovered) && !pressed
        content
            .overlay {
                if hovering {
                    shape.fill(theme.raised).allowsHitTesting(false)
                }
            }
            .overlay {
                if focused {
                    shape.inset(by: -4).strokeBorder(theme.focus, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .scaleEffect(pressed ? 0.985 : 1)
            .animation(OpenNOWMotionToken.quick.animation(reduceMotion: reduceMotion), value: pressed)
            .onHover { isHovering = $0 }
    }
}

extension View {
    func openNowInteractive<S: InsettableShape>(_ shape: S, isPressed: Bool = false, showsHover: Bool = true) -> some View {
        modifier(OpenNOWInteractiveSurface(shape: shape, isPressed: isPressed, showsHover: showsHover))
    }

    /// Caps text inside fixed chrome at `.xxxLarge` and offers the large content viewer instead.
    func openNowChromeText() -> some View {
        self
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityShowsLargeContentViewer()
    }
}

// MARK: - Icons

/// The Lucide glyphs imported from `opennow-qt/res/icons/desktop-*.svg` (template, vector).
enum OpenNOWGlyph: String, CaseIterable {
    case home = "LucideHome"
    case library = "LucideLibrary"
    case store = "LucideStore"
    case settings = "LucideSettings"
    case search = "LucideSearch"
    case sliders = "LucideSliders"
    case gamepad = "LucideGamepad"
    case play = "LucidePlay"
    case plus = "LucidePlus"
    case star = "LucideStar"
    /// `desktop-star.svg` filled as well as stroked, for a favorite (pinned) game.
    case starFill = "LucideStarFill"
    case close = "LucideClose"
    case check = "LucideCheck"
    case lock = "LucideLock"
    case info = "LucideInfo"
}

/// A Lucide glyph at a point size that scales with Dynamic Type, tinted by the foreground style.
struct OpenNOWIcon: View {
    let glyph: OpenNOWGlyph
    @ScaledMetric private var size: CGFloat

    init(_ glyph: OpenNOWGlyph, size: CGFloat = 18, relativeTo: Font.TextStyle = .body) {
        self.glyph = glyph
        _size = ScaledMetric(wrappedValue: size, relativeTo: relativeTo)
    }

    var body: some View {
        Image(glyph.rawValue)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Glass panel

/// Plain alpha with a 1 pt seam, no blur (§1.5). Opaque `panel` under Reduce Transparency.
struct OpenNOWGlassBackground: ViewModifier {
    var radius: CGFloat = OpenNOWRadius.panel
    var strong = false

    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(reduceTransparency ? theme.panel : strong ? theme.glassStrong : theme.glass, in: shape)
            .overlay(shape.strokeBorder(theme.seam, lineWidth: 1))
    }
}

extension View {
    func openNowGlass(radius: CGFloat = OpenNOWRadius.panel, strong: Bool = false) -> some View {
        modifier(OpenNOWGlassBackground(radius: radius, strong: strong))
    }
}

struct OpenNOWGlassPanel<Content: View>: View {
    var radius: CGFloat = OpenNOWRadius.panel
    var strong = false
    var padding: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .openNowGlass(radius: radius, strong: strong)
    }
}

// MARK: - Screen background

/// `DesktopBackdrop.qml` for iOS (§1.6), driven by `AppSettings.background`.
///
/// - art: `shell`, the artwork at 0.58 fading in over 260 ms, the scrim, then a 12 % tint.
/// - gradient: `shell` with a `focus` 22 % glow.
/// - solid: `shell` only.
/// - custom: the user's photo at `backgroundImageOpacity` under the custom scrim.
///
/// Reduce Transparency halves image opacity. Never takes touches.
struct OpenNOWScreenBackground: View {
    let style: AppBackgroundStyle
    /// Hero or first "Jump back in" artwork. Nil falls back to `WallpaperDefault`.
    var art: URL?
    /// Page tint at 12 % over art (Home `#15253A`; Settings none).
    var tint: Color?
    var customFilename: String?
    var imageOpacity: Double = 0.30

    @Environment(\.openNowTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var customImage: UIImage?

    init(settings: AppSettings, art: URL? = nil, tint: Color? = nil) {
        style = settings.background
        self.art = art
        self.tint = tint
        customFilename = settings.catalogWallpaperFilename
        imageOpacity = settings.backgroundImageOpacity
    }

    init(style: AppBackgroundStyle, art: URL? = nil, tint: Color? = nil,
         customFilename: String? = nil, imageOpacity: Double = 0.30) {
        self.style = style
        self.art = art
        self.tint = tint
        self.customFilename = customFilename
        self.imageOpacity = imageOpacity
    }

    /// Portrait iPhone gets the vertical scrim; iPad and landscape get the horizontal one.
    private var isPortraitPhone: Bool {
        horizontalSizeClass == .compact && verticalSizeClass == .regular
    }

    private var transparencyScale: Double { reduceTransparency ? 0.5 : 1 }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                theme.shell
                switch style {
                case .art:
                    artLayer(size: proxy.size)
                    artScrim
                    if let tint {
                        tint.opacity(0.12)
                    }
                case .gradient:
                    LinearGradient(
                        stops: [.init(color: theme.focus.opacity(0.22), location: 0),
                                .init(color: theme.focus.opacity(0), location: 0.4)],
                        startPoint: .top, endPoint: .bottom)
                case .solid:
                    EmptyView()
                case .custom:
                    if let customImage {
                        Image(uiImage: customImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .opacity(imageOpacity * transparencyScale)
                            .transition(.opacity)
                    }
                    LinearGradient(
                        stops: [.init(color: theme.shell.opacity(0.82), location: 0),
                                .init(color: theme.shell.opacity(0.12), location: 0.34),
                                .init(color: theme.shell.opacity(0.24), location: 1)],
                        startPoint: .leading, endPoint: .trailing)
                }
            }
            .task(id: style == .custom ? customFilename : nil) {
                await loadCustomImage(targetPixelSize: Int(max(proxy.size.width, proxy.size.height) * 3))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func artLayer(size: CGSize) -> some View {
        let opacity = 0.58 * transparencyScale
        if let art {
            CachedRemoteImage(url: art, targetPixelSize: Int(max(size.width, size.height) * 2)) { image in
                OpenNOWFadeIn(duration: OpenNOWMotionToken.artFade.duration(reduceMotion: reduceMotion)) {
                    image.resizable().scaledToFill()
                }
            } placeholder: {
                Color.clear
            } failure: {
                Image("WallpaperDefault").resizable().scaledToFill()
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .opacity(opacity)
        } else {
            Image("WallpaperDefault")
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
                .opacity(opacity)
        }
    }

    private var artScrim: some View {
        Group {
            if isPortraitPhone {
                LinearGradient(
                    stops: [.init(color: theme.shell.opacity(0.35), location: 0),
                            .init(color: theme.shell.opacity(0.85), location: 0.45),
                            .init(color: theme.shell, location: 0.62)],
                    startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(
                    stops: [.init(color: theme.shell, location: 0),
                            .init(color: theme.shell.opacity(0.60), location: 0.48),
                            .init(color: theme.shell.opacity(0.88), location: 1)],
                    startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    @MainActor
    private func loadCustomImage(targetPixelSize: Int) async {
        guard style == .custom, let url = CatalogWallpaperStorage.wallpaperURL(for: customFilename) else {
            customImage = nil
            return
        }
        let loaded = await Task.detached(priority: .utility) {
            OpenNOWImageDecoder.downsample(fileURL: url, targetPixelSize: targetPixelSize)
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { customImage = loaded }
    }
}

/// Fades its content in once when it first appears.
struct OpenNOWFadeIn<Content: View>: View {
    let duration: Double
    @ViewBuilder let content: () -> Content
    @State private var visible = false

    var body: some View {
        content()
            .opacity(visible ? 1 : 0)
            .onAppear {
                guard duration > 0 else { visible = true; return }
                withAnimation(.timingCurve(0.33, 1, 0.68, 1, duration: duration)) { visible = true }
            }
    }
}

// MARK: - Page header

/// Toolbar content for an inline, visible navigation bar (§2, §4.4): the leading `pageTitle` and
/// mono subtitle, an empty principal slot, and a trailing slot. `navigationTitle` stays set so
/// UIKit (and the navigation tests) still see the title.
///
/// The bar is `topBar` with a 1 pt seam once content scrolls under it. Before iOS 26 that is the
/// bar's own background and shadow. iOS 26 replaces bar backgrounds with a scroll-edge effect,
/// so there the same fill and seam are drawn behind the bar while the page is scrolled.
struct OpenNOWPageHeader<Trailing: View>: ViewModifier {
    let title: String
    var subtitle: String?
    /// A shorter subtitle, such as "3/6" for "3 of 6 games", kept when the subtitle does not fit
    /// beside the trailing chips. The accessibility label always reads the full subtitle.
    var compactSubtitle: String?
    /// The UIKit title, when it should differ from the one drawn (a wide Settings shows
    /// "Settings" while its stack title names the open category for the back button).
    var navigationTitle: String?
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowHeaderLeadingInset) private var leadingInset
    @Environment(\.colorScheme) private var colorScheme
    @State private var pageWidth: CGFloat = 0

    private var titleText: some View {
        Text(title)
            .font(.openNow.pageTitle)
            .tracking(OpenNOWTracking.pageTitle)
            .foregroundStyle(theme.label)
    }

    private func subtitleText(_ text: String) -> some View {
        Text(text)
            .font(.openNow.monoSubtitle)
            .tracking(OpenNOWTracking.monoSubtitle)
            .foregroundStyle(theme.textMuted)
    }

    /// One way of drawing the title. Each is its own header element with the full label, and
    /// its identifier names the subtitle it draws, so tests can tell what is on screen.
    private func titleRow(_ drawnSubtitle: String?, shrinksTitle: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            titleText
                .minimumScaleFactor(shrinksTitle ? 0.6 : 1)
            if let drawnSubtitle {
                subtitleText(drawnSubtitle)
                    .fixedSize()
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("OpenNOWPageHeader.subtitle=\(drawnSubtitle ?? "")")
    }

    /// Title and chips laid out together, so the chips always keep their room. When the title
    /// and subtitle do not fit beside them, the compact subtitle replaces the subtitle, then
    /// the title shrinks beside it. Without a compact subtitle the subtitle drops, then the title
    /// shrinks. As separate bar items, the bar would instead fold the chips into an overflow menu.
    private var bar: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                titleRow(subtitle)
                    .fixedSize()
                if let compactSubtitle, compactSubtitle != subtitle {
                    titleRow(compactSubtitle)
                        .fixedSize()
                }
                titleRow(compactSubtitle, shrinksTitle: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) { trailing() }
                .fixedSize()
        }
        .openNowChromeText()
        // The bar's 16 pt margins on both sides. The bar centres this item, so room kept for
        // a leading system button (the split view's sidebar toggle) is kept on both sides.
        .frame(width: pageWidth > 32 + 2 * leadingInset ? pageWidth - 32 - 2 * leadingInset : nil)
    }

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { pageWidth = proxy.size.width }
                        .onChangeCompat(of: proxy.size.width) { pageWidth = $0 }
                }
            }
            .navigationTitle(navigationTitle ?? title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    // The page's scheme, not the one the bar picks from the content under it.
                    bar.environment(\.colorScheme, colorScheme)
                }
                // The chips draw their own glass and the title is text on the bar, as on
                // desktop; iOS 26 would otherwise put a shared glass capsule around them.
                .openNowPlainToolbarBackground()
            }
            .modifier(OpenNOWHeaderBarBackground())
    }
}

private struct OpenNOWHeaderLeadingInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Room the page header leaves at its leading edge for a system bar button, such as the
    /// split view's sidebar toggle while the sidebar is hidden.
    var openNowHeaderLeadingInset: CGFloat {
        get { self[OpenNOWHeaderLeadingInsetKey.self] }
        set { self[OpenNOWHeaderLeadingInsetKey.self] = newValue }
    }
}

/// The header fill and a 1 pt `seam` under it while content is scrolled.
///
/// Desktop's `topBar` is `shell` at 66 %, but it only ever lies over the backdrop: desktop pages
/// scroll below the bar, never under it. Here content scrolls under the bar, and at 66 % the
/// hero title and overline behind it read through as ghosted text beside the page title, in
/// both appearances. The fill is therefore `topBar` laid over `shell`, which is opaque `shell`:
/// the bar looks as desktop's does over a flat page, and nothing reads through it.
///
/// Before iOS 26 that fill is the bar's own background, which UIKit shows once content scrolls
/// under it, with its shadow line. iOS 26 bars have no background or shadow, only a scroll-edge
/// effect, so the fill and seam are drawn here, up through the top safe area, while the page's
/// scroll view has moved. The system's soft effect stays under them: the hard style fixes the
/// bar's light/dark style at launch, so the title, chips, search field and status bar kept the
/// old appearance after a live appearance change.
private struct OpenNOWHeaderBarBackground: ViewModifier {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var isScrolled = false

    /// `topBar` over `shell`. `topBar` is `shell` at 66 %, so the result is `shell` itself.
    private var fill: Color { theme.shell }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .toolbarBackground(fill, for: .navigationBar)
                // The soft scroll-edge effect otherwise restyles the bar for the content under
                // it: dark artwork in light mode turned the title, chips and status bar white on
                // the light fill drawn below. The page's own scheme keeps them readable, and
                // follows live appearance changes because it is read from the environment.
                .toolbarColorScheme(colorScheme, for: .navigationBar)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 0.5
                } action: { _, scrolled in
                    isScrolled = scrolled
                }
                .overlay(alignment: .top) {
                    if isScrolled {
                        Rectangle()
                            .fill(theme.seam)
                            .frame(height: 1)
                            .background(alignment: .bottom) {
                                Rectangle()
                                    .fill(fill)
                                    .ignoresSafeArea(edges: .top)
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            content
                .toolbarBackground(fill, for: .navigationBar)
        }
    }
}

private extension ToolbarContent {
    /// iOS 26 puts toolbar items on glass; the page title is text on the bar, as on desktop,
    /// and the trailing chips bring their own glass.
    @ToolbarContentBuilder
    func openNowPlainToolbarBackground() -> some ToolbarContent {
        if #available(iOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

extension View {
    func openNowPageHeader<Trailing: View>(
        _ title: String,
        subtitle: String? = nil,
        compactSubtitle: String? = nil,
        navigationTitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        modifier(OpenNOWPageHeader(title: title, subtitle: subtitle, compactSubtitle: compactSubtitle,
                                   navigationTitle: navigationTitle, trailing: trailing))
    }

    func openNowPageHeader(_ title: String, subtitle: String? = nil, navigationTitle: String? = nil) -> some View {
        modifier(OpenNOWPageHeader(title: title, subtitle: subtitle, navigationTitle: navigationTitle) { EmptyView() })
    }
}
