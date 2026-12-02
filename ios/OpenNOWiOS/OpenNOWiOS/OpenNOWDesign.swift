import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Colour primitives

/// Hex helper so token tables read the same as the desktop QML they mirror.
extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

// MARK: - Theme

/// One sRGB colour plus alpha, kept as numbers so the token table can be compared with the
/// desktop's `Theme.qml` and `DesktopTokens.qml` in tests.
struct OpenNOWThemeColor: Equatable, Hashable {
    /// 0xRRGGBB.
    let hex: UInt32
    let alpha: Double

    init(_ hex: UInt32, alpha: Double = 1) {
        self.hex = hex
        self.alpha = alpha
    }

    /// The same colour at another alpha (Qt's `Qt.rgba(c.r, c.g, c.b, alpha)`).
    func opacity(_ alpha: Double) -> OpenNOWThemeColor {
        OpenNOWThemeColor(hex, alpha: alpha)
    }

    var color: Color { Color(hex: hex, opacity: alpha) }

    #if canImport(UIKit)
    var uiColor: UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
    #endif

    /// WCAG relative luminance, as `Theme.qml`'s `contrastText` computes it.
    var relativeLuminance: Double {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return linear(hex >> 16) * 0.2126 + linear(hex >> 8) * 0.7152 + linear(hex) * 0.0722
    }

    /// Port of `Theme.qml` `contrastText`: dark ink when it out-contrasts white, else white.
    static func contrastText(on background: OpenNOWThemeColor) -> OpenNOWThemeColor {
        let luminance = background.relativeLuminance
        return (luminance + 0.05) / 0.0592 > 1.05 / (luminance + 0.05) ? OpenNOWThemeColor(0x111827) : .white
    }

    static let white = OpenNOWThemeColor(0xFFFFFF)
    static let black = OpenNOWThemeColor(0x000000)
    /// Qt `rgba(0.04, 0.06, 0.10)`, the ink the light tokens are mixed from.
    static let ink = OpenNOWThemeColor(0x0A0F1A)
}

/// The accent choices of desktop `Theme.qml` (`accentChoices`, `accentColor`).
enum ThemeAccent: String, Codable, CaseIterable, Identifiable {
    case green
    case blue
    case violet
    case rose
    case coral
    case amber
    case white

    var id: String { rawValue }

    var label: String {
        switch self {
        case .green: return "Green"
        case .blue: return "Blue"
        case .violet: return "Violet"
        case .rose: return "Rose"
        case .coral: return "Coral"
        case .amber: return "Amber"
        case .white: return "White"
        }
    }

    var dark: OpenNOWThemeColor {
        switch self {
        case .green: return OpenNOWThemeColor(0x6EE7B7)
        case .blue: return OpenNOWThemeColor(0x7FD4FF)
        case .violet: return OpenNOWThemeColor(0xA78BFA)
        case .rose: return OpenNOWThemeColor(0xFF8A9A)
        case .coral: return OpenNOWThemeColor(0xFF8A80)
        case .amber: return OpenNOWThemeColor(0xFFD166)
        case .white: return OpenNOWThemeColor(0xFFFFFF)
        }
    }

    var light: OpenNOWThemeColor {
        switch self {
        case .green: return OpenNOWThemeColor(0x126B4E)
        case .blue: return OpenNOWThemeColor(0x12638C)
        case .violet: return OpenNOWThemeColor(0x7042BA)
        case .rose: return OpenNOWThemeColor(0xAA285B)
        case .coral: return OpenNOWThemeColor(0xA9362C)
        case .amber: return OpenNOWThemeColor(0x806017)
        case .white: return OpenNOWThemeColor(0x374151)
        }
    }

    /// Resolves per appearance, for swatches.
    var color: Color { dynamicColor(dark: dark, light: light) }
}

/// What the accent pickers offer: the theme pack's own accent, or one of the overrides.
enum ThemeAccentChoice: Hashable, Identifiable, CaseIterable {
    case theme
    case accent(ThemeAccent)

    static var allCases: [ThemeAccentChoice] { [.theme] + ThemeAccent.allCases.map { .accent($0) } }

    var id: String {
        switch self {
        case .theme: return "theme"
        case .accent(let accent): return accent.rawValue
        }
    }

    var label: String {
        switch self {
        case .theme: return "Theme"
        case .accent(let accent): return accent.label
        }
    }

    /// The swatch for this choice under a given pack.
    func color(pack: ThemePack = .nocturne) -> Color {
        switch self {
        case .theme: return dynamicColor(dark: pack.accent(light: false), light: pack.accent(light: true))
        case .accent(let accent): return accent.color
        }
    }
}

/// A desktop theme pack (`Theme.qml` `packs`). Adding a pack is adding a row to `all`.
struct ThemePack: Equatable, Identifiable {
    let id: String
    let name: String
    /// "Dark", "Light" or "High contrast". A "Light" pack's `bg` is its light shell and it
    /// brings `darkBg` / `darkAccent` for dark appearance; the others bring `lightBg` / `lightAccent`.
    let category: String
    /// The short caps description desktop shows under the name ("SKY GLASS").
    let detail: String
    let bg: OpenNOWThemeColor
    var lightBg: OpenNOWThemeColor? = nil
    var darkBg: OpenNOWThemeColor? = nil
    let accentColor: OpenNOWThemeColor
    var lightAccent: OpenNOWThemeColor? = nil
    var darkAccent: OpenNOWThemeColor? = nil

    /// The appearance choosing the pack applies (desktop `settingValues`: light for bone and
    /// cobalt, the "Light" packs, dark for the rest).
    var appearance: AppThemeMode { category == "Light" ? .light : .dark }

    /// `Theme.qml` `shell`.
    func shell(light: Bool) -> OpenNOWThemeColor {
        light ? (lightBg ?? bg) : (darkBg ?? bg)
    }

    /// `Theme.qml` `packAccent`.
    func accent(light: Bool) -> OpenNOWThemeColor {
        light ? (lightAccent ?? accentColor) : (darkAccent ?? accentColor)
    }

    // The rows of `Theme.qml` `packs`, in its order.

    static let nocturne = ThemePack(
        id: "nocturne", name: "Nocturne", category: "Dark", detail: "SKY GLASS",
        bg: OpenNOWThemeColor(0x0B0F1A), lightBg: OpenNOWThemeColor(0xEEF3FA),
        accentColor: OpenNOWThemeColor(0x7FD4FF), lightAccent: OpenNOWThemeColor(0x12638C)
    )
    static let aurora = ThemePack(
        id: "aurora", name: "Aurora", category: "Dark", detail: "MINT AURORA",
        bg: OpenNOWThemeColor(0x071A20), lightBg: OpenNOWThemeColor(0xEAF5F2),
        accentColor: OpenNOWThemeColor(0x6EE7B7), lightAccent: OpenNOWThemeColor(0x126B4E)
    )
    static let kraft = ThemePack(
        id: "kraft", name: "Kraft", category: "Dark", detail: "WARM BRASS",
        bg: OpenNOWThemeColor(0x211D17), lightBg: OpenNOWThemeColor(0xF4ECDD),
        accentColor: OpenNOWThemeColor(0xD3A85C), lightAccent: OpenNOWThemeColor(0x796020)
    )
    static let phosphor = ThemePack(
        id: "phosphor", name: "Phosphor", category: "High contrast", detail: "CRT GLOW",
        bg: OpenNOWThemeColor(0x07120B), lightBg: OpenNOWThemeColor(0xEDF8EA),
        accentColor: OpenNOWThemeColor(0x6BFF8A), lightAccent: OpenNOWThemeColor(0x216C31)
    )
    static let bone = ThemePack(
        id: "bone", name: "Bone", category: "Light", detail: "WARM MINIMAL",
        bg: OpenNOWThemeColor(0xEEE7DB), darkBg: OpenNOWThemeColor(0x201D18),
        accentColor: OpenNOWThemeColor(0x7F6A4D), darkAccent: OpenNOWThemeColor(0xD3BA91)
    )
    static let cobalt = ThemePack(
        id: "cobalt", name: "Cobalt", category: "Light", detail: "COBALT PAPER",
        bg: OpenNOWThemeColor(0xF7F9FF), darkBg: OpenNOWThemeColor(0x0E1730),
        accentColor: OpenNOWThemeColor(0x245BDB), darkAccent: OpenNOWThemeColor(0x93B5FF)
    )
    static let hibiscus = ThemePack(
        id: "hibiscus", name: "Hibiscus", category: "Dark", detail: "ROSE GLASS",
        bg: OpenNOWThemeColor(0x1F0C18), lightBg: OpenNOWThemeColor(0xFAEDF3),
        accentColor: OpenNOWThemeColor(0xFF6F9F), lightAccent: OpenNOWThemeColor(0xAA285B)
    )
    static let chapel = ThemePack(
        id: "chapel", name: "Chapel", category: "Dark", detail: "GOLD GLASS",
        bg: OpenNOWThemeColor(0x151225), lightBg: OpenNOWThemeColor(0xF3EFF9),
        accentColor: OpenNOWThemeColor(0xFFD166), lightAccent: OpenNOWThemeColor(0x806017)
    )

    /// Every pack the app ships. The first is the fallback for unknown ids, as on desktop.
    static let all: [ThemePack] = [.nocturne, .aurora, .kraft, .phosphor, .bone, .cobalt, .hibiscus, .chapel]

    static func pack(id: String) -> ThemePack {
        all.first { $0.id == id } ?? all[0]
    }
}

/// Every colour token for one appearance. Built by `OpenNOWTheme`; read through the theme's
/// dynamic members (`theme.shell`), which resolve per colour scheme.
struct OpenNOWThemeTokens: Equatable {
    let isLight: Bool

    let shell: OpenNOWThemeColor
    let panel: OpenNOWThemeColor
    /// Selected pill and primary button fill.
    let face: OpenNOWThemeColor
    let faceText: OpenNOWThemeColor
    let label: OpenNOWThemeColor
    let textMuted: OpenNOWThemeColor
    /// Decorative only. Never carries information.
    let textFaint: OpenNOWThemeColor
    let seam: OpenNOWThemeColor
    let seamSoft: OpenNOWThemeColor
    let raised: OpenNOWThemeColor
    let raisedStrong: OpenNOWThemeColor
    let glass: OpenNOWThemeColor
    let glassStrong: OpenNOWThemeColor
    let topBar: OpenNOWThemeColor
    let fieldFill: OpenNOWThemeColor
    let controlTrack: OpenNOWThemeColor
    let focus: OpenNOWThemeColor
    let focusText: OpenNOWThemeColor
    let mediaForeground: OpenNOWThemeColor
    let mediaMuted: OpenNOWThemeColor
    let successText: OpenNOWThemeColor
    let warningText: OpenNOWThemeColor
    let dangerText: OpenNOWThemeColor

    // Constants, the same in both appearances.
    let mint = OpenNOWThemeColor(0x6EE7B7)
    let violet = OpenNOWThemeColor(0xA78BFA)
    let yellow = OpenNOWThemeColor(0xFFD166)
    let coral = OpenNOWThemeColor(0xFF8A80)
    /// The owned dot.
    let green = OpenNOWThemeColor(0x1DB954)
    let ledAmber = OpenNOWThemeColor(0xF5A623)
    let cartSteam = OpenNOWThemeColor(0x26364A)
    let cartEpic = OpenNOWThemeColor(0x1B1B1F)
    let cartUbisoft = OpenNOWThemeColor(0x3A5BD9)
    let cartXbox = OpenNOWThemeColor(0x107C41)
    let cartGog = OpenNOWThemeColor(0x7B3FE4)
    let cartBattlenet = OpenNOWThemeColor(0x2E7CB8)
    let cartOther = OpenNOWThemeColor(0x252A35)
    let modalScrim = OpenNOWThemeColor(0x040D10, alpha: 0.78)
    let sheetScrim = OpenNOWThemeColor(0x05070C, alpha: 0.58)

    init(pack: ThemePack, accentOverride: ThemeAccent?, translucent: Bool, light: Bool) {
        let ink = OpenNOWThemeColor.ink
        let white = OpenNOWThemeColor.white
        let shell = pack.shell(light: light)
        let focus = accentOverride.map { light ? $0.light : $0.dark } ?? pack.accent(light: light)

        isLight = light
        self.shell = shell
        panel = light ? OpenNOWThemeColor(0xF7F9FC) : OpenNOWThemeColor(0x151B27)
        face = light ? OpenNOWThemeColor(0x111827) : white
        faceText = light ? white : OpenNOWThemeColor(0x111827)
        label = light ? OpenNOWThemeColor(0x111827) : white
        textMuted = light ? ink.opacity(0.64) : white.opacity(0.64)
        textFaint = light ? ink.opacity(0.32) : white.opacity(Double(0x52) / 255)
        seam = light ? ink.opacity(0.14) : white.opacity(0.14)
        seamSoft = light ? ink.opacity(0.06) : white.opacity(Double(0x0F) / 255)
        raised = light ? ink.opacity(0.08) : white.opacity(Double(0x14) / 255)
        raisedStrong = light ? ink.opacity(0.12) : white.opacity(Double(0x1F) / 255)
        glass = shell.opacity(translucent ? 0.52 : 0.72)
        glassStrong = shell.opacity(translucent ? 0.74 : 0.94)
        topBar = shell.opacity(0.66)
        fieldFill = light ? raised : OpenNOWThemeColor.black.opacity(0.35)
        controlTrack = OpenNOWThemeColor.black.opacity(light ? 0.04 : 0.35)
        self.focus = focus
        focusText = OpenNOWThemeColor.contrastText(on: focus)
        mediaForeground = white
        mediaMuted = white.opacity(0.64)
        successText = light ? OpenNOWThemeColor(0x126B4E) : OpenNOWThemeColor(0x1DB954)
        warningText = light ? OpenNOWThemeColor(0x806017) : OpenNOWThemeColor(0xFFD166)
        dangerText = light ? OpenNOWThemeColor(0x9F1239) : OpenNOWThemeColor(0xFFB4AE)
    }
}

/// The resolved theme: desktop Nocturne tokens for both appearances, the chosen accent and the
/// translucency switch. Injected once at the root as `\.openNowTheme`.
///
/// `theme.focus` (any token name) is a `Color` that resolves per colour scheme, so it stays
/// correct under a subtree's forced `.colorScheme(.dark)` such as the stream and queue.
@dynamicMemberLookup
struct OpenNOWTheme: Equatable {
    let pack: ThemePack
    let accentOverride: ThemeAccent?
    let translucent: Bool
    let dark: OpenNOWThemeTokens
    let light: OpenNOWThemeTokens

    init(pack: ThemePack = .nocturne, accentOverride: ThemeAccent? = nil, translucent: Bool = false) {
        self.pack = pack
        self.accentOverride = accentOverride
        self.translucent = translucent
        dark = OpenNOWThemeTokens(pack: pack, accentOverride: accentOverride, translucent: translucent, light: false)
        light = OpenNOWThemeTokens(pack: pack, accentOverride: accentOverride, translucent: translucent, light: true)
    }

    init(settings: AppSettings) {
        self.init(
            pack: ThemePack.pack(id: settings.themePack),
            accentOverride: settings.themeAccentOverride ? settings.themeAccent : nil,
            translucent: settings.translucentUI
        )
    }

    func tokens(for colorScheme: ColorScheme) -> OpenNOWThemeTokens {
        colorScheme == .light ? light : dark
    }

    subscript(dynamicMember keyPath: KeyPath<OpenNOWThemeTokens, OpenNOWThemeColor>) -> Color {
        dynamicColor(dark: dark[keyPath: keyPath], light: light[keyPath: keyPath])
    }

    static let standard = OpenNOWTheme()
}

#if canImport(UIKit)
private func dynamicColor(dark: OpenNOWThemeColor, light: OpenNOWThemeColor) -> Color {
    let darkColor = dark.uiColor
    let lightColor = light.uiColor
    return Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light ? lightColor : darkColor
    })
}
#else
private func dynamicColor(dark: OpenNOWThemeColor, light: OpenNOWThemeColor) -> Color { dark.color }
#endif

// MARK: - Quality ladder

/// Shared by the stats HUD, the session report and the pre-flight deck.
enum StreamQualityLevel: Equatable {
    case good
    case fair
    case poor

    /// `nil` when the metric is fine and should render in the normal text colour.
    ///
    /// There is deliberately no tint for `.good`: tinting the normal case is what makes the
    /// abnormal one hard to spot. Shared by the in-stream stats HUD and the post-session report so
    /// the two never disagree about what "bad" looks like.
    func tint(_ theme: OpenNOWTheme) -> Color? {
        switch self {
        case .good: return nil
        case .fair: return theme.warningText
        case .poor: return theme.dangerText
        }
    }

    /// Redundant glyph for Differentiate Without Color. Colour is never the only signal.
    var glyph: String? {
        switch self {
        case .good: return nil
        case .fair: return "triangle.fill"
        case .poor: return "exclamationmark.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .good: return "Good"
        case .fair: return "Fair"
        case .poor: return "Poor"
        }
    }

    /// Bands live in `StreamQualityLadder` so the HUD, the session report and the server picker
    /// cannot drift into disagreeing about what "poor" means.
    static func from(score: Int) -> StreamQualityLevel {
        StreamQualityLadder.level(forScore: score)
    }
}

// MARK: - Metrics

/// One spacing scale, so gutters and padding stop being decided independently at each call site.
enum OpenNOWSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    /// Distance from content to the edge of the screen. Wider at regular width.
    static func screenEdge(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? xl : lg
    }

    /// Horizontal gap between cards in the catalog grid.
    static let gridGutter: CGFloat = 12

    /// Vertical gap between rows — larger than the gutter, to separate captions from the art below.
    static let gridRowGap: CGFloat = 16

    /// Minimum interactive target. 48 in-stream, where a thumb is already gripping a controller.
    static let hitTarget: CGFloat = 44
    static let hitTargetInStream: CGFloat = 48
}

extension OpenNOWSpacing {
    // Redesign scale (desktop `DesktopTokens.qml`, scaled to points).

    /// Distance from content to the screen edge: 16 on iPhone, 24 at regular width.
    static func gutter(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 24 : 16
    }

    static func shelfGap(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 14 : 12
    }

    static func rowInsetH(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 20 : 16
    }

    static func rowInsetV(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 16 : 14
    }

    static let rowMinHeight: CGFloat = 60
}

/// Corner radii. `xs`…`xl` are the original scale; the named ones are the redesign's.
enum OpenNOWRadius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24

    static let badge: CGFloat = 7
    static let control: CGFloat = 10
    static let chip: CGFloat = 11
    static let tile: CGFloat = 12
    static let panel: CGFloat = 14
    static let card: CGFloat = 16
    static let drawer: CGFloat = 20
    static let modal: CGFloat = 24
    static let glass: CGFloat = 28

    /// Console-only square tile: 18 on iPad, 14 on iPhone, 3 more when focused.
    static func squareTile(isPad: Bool, focused: Bool) -> CGFloat {
        (isPad ? 18 : 14) + (focused ? 3 : 0)
    }

    static let icon32: CGFloat = 11
}

/// Duration and easing tokens, replacing values picked independently across the UI.
enum OpenNOWMotion {
    /// Press, toggle, selection — anything that must feel instantaneous.
    static let fast = Animation.easeOut(duration: 0.12)

    /// Focus, hover, chip and tab changes, panel slide.
    static let standard = Animation.spring(response: 0.26, dampingFraction: 0.9)

    /// Sheets and page transitions, where the movement itself carries meaning.
    static let emphasized = Animation.spring(response: 0.42, dampingFraction: 0.86)

    /// Rolling integers — queue position, timers.
    static let numeric = Animation.spring(response: 0.32, dampingFraction: 0.82)

    static let shimmerDuration: Double = 1.1
    static let carouselAdvanceSeconds: Double = 6
    static let bannerDismissSeconds: Double = 3.2
}

/// Redesign motion tokens (desktop durations, out-cubic). Every one is zero under Reduce Motion,
/// so `animation(reduceMotion:)` returns nil there.
enum OpenNOWMotionToken: Double, CaseIterable {
    case focus = 0.14
    case tileScale = 0.09
    case quick = 0.12
    case sheetIn = 0.2
    case sheetOut = 0.16
    case pageEnter = 0.17
    case artFade = 0.26
    case toggle = 0.15

    var duration: Double { rawValue }

    func duration(reduceMotion: Bool) -> Double { reduceMotion ? 0 : rawValue }

    func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.33, 1, 0.68, 1, duration: rawValue)
    }
}

// MARK: - Typography

/// The bundled faces, by PostScript name (`Fonts/`, registered in `Info.plist` `UIAppFonts`).
enum NunitoWeight: String, CaseIterable {
    case semiBold = "Nunito-SemiBold"
    case bold = "Nunito-Bold"
    case extraBold = "Nunito-ExtraBold"
    case black = "Nunito-Black"
}

enum OpenNOWFont {
    static let monoMedium = "IBMPlexMono-Medium"
    static let monoBold = "IBMPlexMono-Bold"

    /// Every bundled PostScript name.
    static let bundledFaces = NunitoWeight.allCases.map(\.rawValue) + [monoMedium, monoBold]

    /// Nunito at a design size that scales with Dynamic Type like `relativeTo`.
    static func nunito(_ size: CGFloat, _ weight: NunitoWeight, relativeTo: Font.TextStyle) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: relativeTo)
    }

    /// IBM Plex Mono. Qt's DemiBold maps to Bold, because only Medium and Bold are bundled.
    static func mono(_ size: CGFloat, bold: Bool = true, relativeTo: Font.TextStyle) -> Font {
        .custom(bold ? monoBold : monoMedium, size: size, relativeTo: relativeTo)
    }
}

/// The touch-mode type ramp, as `Font.openNow.pageTitle`. Body text is never below 15 pt and no
/// text is below 11 pt; every token scales with Dynamic Type through its `relativeTo` style.
struct OpenNOWTypeRamp {
    let pageTitle = OpenNOWFont.nunito(28, .black, relativeTo: .title)
    let heroTitle = OpenNOWFont.nunito(34, .black, relativeTo: .largeTitle)
    let sheetTitle = OpenNOWFont.nunito(24, .black, relativeTo: .title2)
    let shelfHeading = OpenNOWFont.nunito(19, .black, relativeTo: .title3)
    let rowTitle = OpenNOWFont.nunito(16, .extraBold, relativeTo: .body)
    let body = OpenNOWFont.nunito(16, .bold, relativeTo: .body)
    let button = OpenNOWFont.nunito(16, .extraBold, relativeTo: .headline)
    let primaryButton = OpenNOWFont.nunito(16, .black, relativeTo: .headline)
    let caption = OpenNOWFont.nunito(13, .semiBold, relativeTo: .footnote)
    let small = OpenNOWFont.nunito(12, .bold, relativeTo: .caption)
    let posterTitle = OpenNOWFont.nunito(13, .black, relativeTo: .footnote)
    let monoSubtitle = OpenNOWFont.mono(12, relativeTo: .caption)
    let overline = OpenNOWFont.mono(11, relativeTo: .caption2)
    let monoValue = OpenNOWFont.mono(14, relativeTo: .subheadline)
    /// Uppercased, in `textMuted`.
    let sectionHeader = OpenNOWFont.nunito(12, .extraBold, relativeTo: .caption)
}

/// Letter spacing that goes with the ramp tokens that have any.
enum OpenNOWTracking {
    static let pageTitle: CGFloat = -0.56
    static let heroTitle: CGFloat = -0.68
    static let sheetTitle: CGFloat = -0.5
    static let monoSubtitle: CGFloat = 0.45
    static let sectionHeader: CGFloat = 1.2
}

extension Font {
    static let openNow = OpenNOWTypeRamp()
}

private struct OpenNOWOverlineModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let size: CGFloat
    let lineLimit: Int?

    func body(content: Content) -> some View {
        content
            .font(OpenNOWFont.mono(size, relativeTo: .caption2))
            .textCase(.uppercase)
            .tracking(size * (dynamicTypeSize.isAccessibilitySize ? 0.04 : 0.12))
            .lineLimit(lineLimit)
    }
}

extension View {
    /// Plex Bold capitals with wide tracking, narrowed at accessibility sizes.
    /// Pass `lineLimit: nil` for a heading that must wrap rather than cut at accessibility sizes.
    func openNowOverline(_ size: CGFloat = 11, lineLimit: Int? = 1) -> some View {
        modifier(OpenNOWOverlineModifier(size: size, lineLimit: lineLimit))
    }
}

extension View {
    /// Tabular figures for a value that updates in place.
    func openNowNumeric() -> some View {
        self.monospacedDigit()
    }
}

// MARK: - Environment

private struct OpenNOWThemeKey: EnvironmentKey {
    static let defaultValue = OpenNOWTheme.standard
}

extension EnvironmentValues {
    /// The resolved theme. Read this rather than any fixed colour.
    var openNowTheme: OpenNOWTheme {
        get { self[OpenNOWThemeKey.self] }
        set { self[OpenNOWThemeKey.self] = newValue }
    }
}

private struct OpenNOWThemeModifier: ViewModifier {
    let settings: AppSettings
    let darkSurfaceCovers: Bool

    /// Set once a covering dark surface has faded in, so the content under it does not visibly
    /// turn dark while the surface is still transparent. Cleared as soon as it starts to leave.
    @State private var darkSurfaceSettled = false

    /// `--opennow-theme-pack` in debug builds; the stored settings otherwise.
    private var themeSettings: AppSettings {
        #if DEBUG
        guard let pack = OpenNOWDebugLaunchOptions.themePack else { return settings }
        var settings = settings
        settings.themePack = pack
        return settings
        #else
        return settings
        #endif
    }

    func body(content: Content) -> some View {
        let theme = OpenNOWTheme(settings: themeSettings)
        #if DEBUG
        let appearance = OpenNOWDebugLaunchOptions.appearance ?? settings.appTheme
        #else
        let appearance = settings.appTheme
        #endif
        content
            .environment(\.openNowTheme, theme)
            .tint(theme.focus)
            // The status bar follows the window's appearance, not a subtree's forced
            // `.colorScheme(.dark)`, so a dark surface covering the app needs the window dark too
            // or the clock is drawn dark on dark.
            .preferredColorScheme(darkSurfaceCovers && darkSurfaceSettled ? .dark : appearance.colorScheme)
            .modifier(OpenNOWDebugDynamicTypeModifier())
            .task(id: darkSurfaceCovers) {
                guard darkSurfaceCovers else {
                    darkSurfaceSettled = false
                    return
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                if !Task.isCancelled { darkSurfaceSettled = true }
            }
    }
}

/// Applies `--opennow-dynamic-type` in debug builds; does nothing otherwise.
private struct OpenNOWDebugDynamicTypeModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if let size = OpenNOWDebugLaunchOptions.dynamicTypeSize {
            content.dynamicTypeSize(size)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Applies the whole theme in one place: the token environment, the accent tint for system
    /// controls, and the appearance (nil follows the system). `darkSurfaceCovers` is true while
    /// an always-dark surface (the queue) covers the whole window: the window turns dark under
    /// it, so the status bar is drawn light.
    func openNowTheme(_ settings: AppSettings, darkSurfaceCovers: Bool = false) -> some View {
        modifier(OpenNOWThemeModifier(settings: settings, darkSurfaceCovers: darkSurfaceCovers))
    }
}

// MARK: - Shared modifiers

extension View {
    /// Guarantees WCAG 2.5.8 / HIG minimum target size without every call site inventing its own
    /// padding. Applies to the hit region only — the drawn glyph keeps its own size.
    func minimumHitTarget(_ size: CGFloat = OpenNOWSpacing.hitTarget) -> some View {
        self
            .frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
    }

    /// Controller focus ring. Appears only after the first controller event; see
    /// `ControllerFocusCoordinator`. Two points at the element's own radius, plus a small scale
    /// so the ring reads even when the accent is close to the artwork behind it.
    func openNowFocusRing(
        _ focused: Bool,
        accent: Color,
        radius: CGFloat = OpenNOWRadius.md,
        scale: CGFloat = 1.04
    ) -> some View {
        self
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(accent, lineWidth: focused ? 2 : 0)
            }
            .scaleEffect(focused ? scale : 1)
            .animation(OpenNOWMotion.standard, value: focused)
    }
}

// Per-metric quality readings live in `StreamQuality` (SessionReport.swift), built from the same
// score ladders the session report uses. There is deliberately no second set of thresholds here:
// an earlier draft had one, and it let the in-stream HUD call a session bad while the report that
// followed it called the same session Good.
