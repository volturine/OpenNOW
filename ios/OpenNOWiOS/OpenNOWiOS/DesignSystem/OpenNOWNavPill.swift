import SwiftUI

// MARK: - Tabs

/// The app's four destinations, in pill, sidebar and `TabView` order (§3, §4.2).
enum OpenNOWTab: String, CaseIterable, Hashable, Identifiable {
    case home
    case library
    case store
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .store: return "Store"
        case .settings: return "Settings"
        }
    }

    var glyph: OpenNOWGlyph {
        switch self {
        case .home: return .home
        case .library: return .library
        case .store: return .store
        case .settings: return .settings
        }
    }
}

/// Which navigation container the touch shell uses (§4.1). The split view needs room in both
/// directions; Plus and Pro Max phones in landscape are regular wide but compact tall and get
/// the pill, as do Slide Over and small Stage Manager windows.
enum OpenNOWShellLayout: Equatable {
    case pill
    case split

    init(horizontal: UserInterfaceSizeClass?, vertical: UserInterfaceSizeClass?) {
        self = horizontal == .regular && vertical == .regular ? .split : .pill
    }
}

// MARK: - Nav pill

/// The floating iPhone navigation (§4.2): Home, Library, Store and Settings, a seam, then Search,
/// and Console mode where console mode applies (an iPhone in landscape, an iPad window).
///
/// The selected tab is a `face` capsule with its label up to `.xLarge`; from `.xxLarge` it is
/// icon-only. Either way the pill is a `ViewThatFits` of the labelled bar and the icon-only bar,
/// so narrow or zoomed screens fall back cleanly. Every item is 44 × 44; landscape (compact
/// height) uses the 52 pt bar with 4 pt padding.
struct OpenNOWNavPill: View {
    enum Variant {
        /// Labelled when the text size allows and it fits; icon-only otherwise.
        case automatic
        case labelled
        case iconOnly
    }

    let selection: OpenNOWTab
    var session: SessionStatusSummary?
    var variant: Variant = .automatic
    let onSelect: (OpenNOWTab) -> Void
    let onSearch: () -> Void
    /// The Console mode item (§5.2); nil hides it, where console mode does not apply.
    var onConsoleMode: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    static let itemSide: CGFloat = 44
    /// Space the shell leaves above and below the bar (`ContentView.pillSurface`).
    static let outerTopPadding: CGFloat = 4
    static let outerBottomPadding: CGFloat = 8

    static func barHeight(landscape: Bool) -> CGFloat { landscape ? 52 : 56 }

    /// Labels show only up to `.xLarge` (§4.2).
    static func allowsLabels(at size: DynamicTypeSize) -> Bool { size <= .xLarge }

    var body: some View {
        switch variant {
        case .labelled:
            bar(labelled: true)
        case .iconOnly:
            bar(labelled: false)
        case .automatic:
            if Self.allowsLabels(at: dynamicTypeSize) {
                ViewThatFits(in: .horizontal) {
                    bar(labelled: true)
                    bar(labelled: false)
                }
            } else {
                bar(labelled: false)
            }
        }
    }

    private var isLandscape: Bool { verticalSizeClass == .compact }

    private func bar(labelled: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(OpenNOWTab.allCases) { tab in
                OpenNOWNavPillItem(
                    glyph: tab.glyph,
                    title: tab.title,
                    isSelected: tab == selection,
                    showsLabel: labelled && tab == selection,
                    sessionTone: tab == .home ? session?.tone : nil,
                    accessibilityValue: tab == .home ? session?.homeAccessibilityValue : nil
                ) {
                    onSelect(tab)
                }
            }
            OpenNOWNavPillDivider()
            OpenNOWNavPillItem(glyph: .search, title: "Search", isSelected: false, showsLabel: false,
                               sessionTone: nil, accessibilityValue: nil, action: onSearch)
            if let onConsoleMode {
                OpenNOWNavPillItem(glyph: .gamepad, title: "Console mode", isSelected: false, showsLabel: false,
                                   sessionTone: nil, accessibilityValue: nil, action: onConsoleMode)
            }
        }
        .padding(isLandscape ? 4 : 6)
        .frame(height: Self.barHeight(landscape: isLandscape))
        .openNowGlass(radius: isLandscape ? 26 : 28, strong: true)
        .fixedSize()
    }
}

private struct OpenNOWNavPillDivider: View {
    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.seam)
            .frame(width: 1, height: 22)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

private struct OpenNOWNavPillItem: View {
    let glyph: OpenNOWGlyph
    let title: String
    let isSelected: Bool
    let showsLabel: Bool
    let sessionTone: SessionStatusSummary.Tone?
    let accessibilityValue: String?
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 22 pt through `.xxxLarge`, 26 pt at accessibility sizes.
    private var iconSide: CGFloat { dynamicTypeSize.isAccessibilitySize ? 26 : 22 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon
                if showsLabel {
                    Text(title)
                        .font(OpenNOWFont.nunito(15, .black, relativeTo: .subheadline))
                        .lineLimit(1)
                        .fixedSize()
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            }
            .foregroundStyle(isSelected ? theme.faceText : theme.label.opacity(0.88))
            .padding(.leading, showsLabel ? 12 : 0)
            .padding(.trailing, showsLabel ? 14 : 0)
            .frame(minWidth: OpenNOWNavPill.itemSide, minHeight: OpenNOWNavPill.itemSide)
            .frame(height: OpenNOWNavPill.itemSide)
            .background {
                if isSelected {
                    Capsule().fill(theme.face)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .animation(OpenNOWMotionToken.quick.animation(reduceMotion: reduceMotion), value: isSelected)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Image(glyph.rawValue).renderingMode(.template)
            Text(title)
        }
    }

    private var icon: some View {
        Image(glyph.rawValue)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: iconSide, height: iconSide)
            .overlay(alignment: .topTrailing) {
                if let sessionTone {
                    OpenNOWSessionStatusDot(tone: sessionTone, spinsWhileChecking: false)
                        .padding(1.5)
                        .background(theme.glassStrong, in: Circle())
                        .offset(x: 4, y: -3)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Clearance

/// Measures the shell's padded pill, the height every page must keep its content above.
struct OpenNOWNavPillHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Keeps every page of the pill shell clear of the floating pill (§4.2).
///
/// SwiftUI does not pass a `safeAreaInset` on the `TabView` down to the pages UIKit hosts in it,
/// root or pushed, so their lists and scroll views ran under the pill. The tab bar controller's
/// `additionalSafeAreaInsets` reaches all of them, Forms included, and backgrounds that ignore
/// the safe area still run under the pill. Put this in a tab's content; it sets the bottom inset
/// on the tab bar controller above it, and does nothing where there is none (the iPad split view).
struct OpenNOWNavPillClearance: UIViewControllerRepresentable {
    /// The padded pill's measured height; 0 while the pill is hidden.
    let bottom: CGFloat

    func makeUIViewController(context: Context) -> Controller {
        Controller(bottom: bottom)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.bottom = bottom
    }

    final class Controller: UIViewController {
        var bottom: CGFloat {
            didSet { apply() }
        }

        init(bottom: CGFloat) {
            self.bottom = bottom
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.isHidden = true
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        private func apply() {
            var ancestor = parent
            while let controller = ancestor, !(controller is UITabBarController) {
                ancestor = controller.parent
            }
            guard let tabs = ancestor, tabs.additionalSafeAreaInsets.bottom != bottom else { return }
            tabs.additionalSafeAreaInsets.bottom = bottom
        }
    }
}

// MARK: - Shell requests

private struct OpenNOWSearchRequestKey: EnvironmentKey {
    static let defaultValue = 0
}

private struct OpenNOWTabReselectionKey: EnvironmentKey {
    static let defaultValue = 0
}

/// Switches the shell to another tab, optionally asking that page to open its search. Pages use
/// it for "See all ›" and for Home's Search, which goes to Library (§3). Does nothing outside
/// the shell.
struct OpenNOWOpenTabAction {
    var handler: (OpenNOWTab, Bool) -> Void = { _, _ in }

    func callAsFunction(_ tab: OpenNOWTab, focusSearch: Bool = false) {
        handler(tab, focusSearch)
    }
}

private struct OpenNOWOpenTabKey: EnvironmentKey {
    static let defaultValue = OpenNOWOpenTabAction()
}

extension EnvironmentValues {
    /// Increases each time the pill's Search is used on this page; the page focuses its search.
    var openNowSearchRequest: Int {
        get { self[OpenNOWSearchRequestKey.self] }
        set { self[OpenNOWSearchRequestKey.self] = newValue }
    }

    /// Increases each time this page's tab is chosen again while showing; the page pops to its
    /// root, or scrolls to the top when it is already there.
    var openNowTabReselection: Int {
        get { self[OpenNOWTabReselectionKey.self] }
        set { self[OpenNOWTabReselectionKey.self] = newValue }
    }

    var openNowOpenTab: OpenNOWOpenTabAction {
        get { self[OpenNOWOpenTabKey.self] }
        set { self[OpenNOWOpenTabKey.self] = newValue }
    }
}

/// The anchor a page puts at the top of its scroll content so a tab reselection can return there.
enum OpenNOWScrollTop {
    static let id = "openNowScrollTop"

    static func scroll(_ proxy: ScrollViewProxy) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeOut(duration: 0.25)) {
            proxy.scrollTo(id, anchor: .top)
        }
    }
}
