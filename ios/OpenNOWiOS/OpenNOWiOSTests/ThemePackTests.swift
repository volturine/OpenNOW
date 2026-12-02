import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 4a: the desktop theme packs as data, and the translucent interface switch.
@MainActor
final class ThemePackTests: XCTestCase {
    private static let settingsKey = "OpenNOW.iOS.settings"
    private var savedSettings: Data?

    override func setUp() {
        super.setUp()
        // The store saves what the console test changes; keep the host app's own settings.
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
    }

    override func tearDown() {
        if let savedSettings {
            UserDefaults.standard.set(savedSettings, forKey: Self.settingsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.settingsKey)
        }
        super.tearDown()
    }

    private func assertColor(_ color: OpenNOWThemeColor, _ hex: UInt32, alpha: Double = 1,
                             _ message: String, line: UInt = #line) {
        XCTAssertEqual(String(color.hex, radix: 16), String(hex, radix: 16), "\(message) hex", line: line)
        XCTAssertEqual(color.alpha, alpha, accuracy: 0.002, "\(message) alpha", line: line)
    }

    /// `Theme.qml` `packs`, resolved with its rules: `shell` = light ? (lightBg || bg) : (darkBg || bg)
    /// and the pack accent = light ? (lightAccent || accent) : (darkAccent || accent).
    func testThemePacksMatchDesktop() {
        struct Row {
            let id: String, name: String, category: String, detail: String
            let darkShell: UInt32, darkFocus: UInt32, lightShell: UInt32, lightFocus: UInt32
        }
        let rows = [
            Row(id: "nocturne", name: "Nocturne", category: "Dark", detail: "SKY GLASS",
                darkShell: 0x0B0F1A, darkFocus: 0x7FD4FF, lightShell: 0xEEF3FA, lightFocus: 0x12638C),
            Row(id: "aurora", name: "Aurora", category: "Dark", detail: "MINT AURORA",
                darkShell: 0x071A20, darkFocus: 0x6EE7B7, lightShell: 0xEAF5F2, lightFocus: 0x126B4E),
            Row(id: "kraft", name: "Kraft", category: "Dark", detail: "WARM BRASS",
                darkShell: 0x211D17, darkFocus: 0xD3A85C, lightShell: 0xF4ECDD, lightFocus: 0x796020),
            Row(id: "phosphor", name: "Phosphor", category: "High contrast", detail: "CRT GLOW",
                darkShell: 0x07120B, darkFocus: 0x6BFF8A, lightShell: 0xEDF8EA, lightFocus: 0x216C31),
            Row(id: "bone", name: "Bone", category: "Light", detail: "WARM MINIMAL",
                darkShell: 0x201D18, darkFocus: 0xD3BA91, lightShell: 0xEEE7DB, lightFocus: 0x7F6A4D),
            Row(id: "cobalt", name: "Cobalt", category: "Light", detail: "COBALT PAPER",
                darkShell: 0x0E1730, darkFocus: 0x93B5FF, lightShell: 0xF7F9FF, lightFocus: 0x245BDB),
            Row(id: "hibiscus", name: "Hibiscus", category: "Dark", detail: "ROSE GLASS",
                darkShell: 0x1F0C18, darkFocus: 0xFF6F9F, lightShell: 0xFAEDF3, lightFocus: 0xAA285B),
            Row(id: "chapel", name: "Chapel", category: "Dark", detail: "GOLD GLASS",
                darkShell: 0x151225, darkFocus: 0xFFD166, lightShell: 0xF3EFF9, lightFocus: 0x806017),
        ]
        XCTAssertEqual(ThemePack.all.map(\.id), rows.map(\.id), "Theme.qml order")
        XCTAssertEqual(ThemePack.all.first, .nocturne, "Nocturne stays the fallback")

        for row in rows {
            let pack = ThemePack.pack(id: row.id)
            XCTAssertEqual(pack.id, row.id)
            XCTAssertEqual(pack.name, row.name, row.id)
            XCTAssertEqual(pack.category, row.category, row.id)
            XCTAssertEqual(pack.detail, row.detail, row.id)

            var settings = AppSettings.default
            settings.themePack = row.id
            let theme = OpenNOWTheme(settings: settings)
            XCTAssertEqual(theme.pack, pack)
            let dark = theme.tokens(for: .dark)
            let light = theme.tokens(for: .light)
            assertColor(dark.shell, row.darkShell, "\(row.id) dark shell")
            assertColor(dark.focus, row.darkFocus, "\(row.id) dark focus")
            assertColor(light.shell, row.lightShell, "\(row.id) light shell")
            assertColor(light.focus, row.lightFocus, "\(row.id) light focus")
            // contrastText: every pack accent takes dark ink in dark and white in light.
            assertColor(dark.focusText, 0x111827, "\(row.id) dark focusText")
            assertColor(light.focusText, 0xFFFFFF, "\(row.id) light focusText")
            // Shell-derived surfaces follow the pack.
            assertColor(dark.glass, row.darkShell, alpha: 0.72, "\(row.id) dark glass")
            assertColor(light.glassStrong, row.lightShell, alpha: 0.94, "\(row.id) light glassStrong")
            assertColor(dark.topBar, row.darkShell, alpha: 0.66, "\(row.id) dark topBar")
            // The rest of the table does not depend on the pack.
            XCTAssertEqual(dark.panel, OpenNOWTheme().dark.panel, row.id)
            XCTAssertEqual(light.face, OpenNOWTheme().light.face, row.id)
        }
    }

    /// Packs in the "Light" category carry their light values in `bg` / `accent` and bring
    /// `darkBg` / `darkAccent` for dark appearance; the others the other way round.
    func testLightPacksUseDarkValuesInDarkAppearance() {
        let lightPacks = ThemePack.all.filter { $0.category == "Light" }
        XCTAssertEqual(lightPacks.map(\.id), ["bone", "cobalt"])
        for pack in ThemePack.all {
            if pack.category == "Light" {
                XCTAssertNil(pack.lightBg, pack.id)
                XCTAssertNil(pack.lightAccent, pack.id)
                XCTAssertEqual(pack.shell(light: false), pack.darkBg, pack.id)
                XCTAssertEqual(pack.accent(light: false), pack.darkAccent, pack.id)
                XCTAssertEqual(pack.shell(light: true), pack.bg, pack.id)
                XCTAssertEqual(pack.accent(light: true), pack.accentColor, pack.id)
            } else {
                XCTAssertNil(pack.darkBg, pack.id)
                XCTAssertNil(pack.darkAccent, pack.id)
                XCTAssertEqual(pack.shell(light: false), pack.bg, pack.id)
                XCTAssertEqual(pack.shell(light: true), pack.lightBg, pack.id)
            }
        }
    }

    /// An accent override wins over the pack accent, translucency lowers glass alpha on the pack's
    /// shell, and an unknown stored id falls back to Nocturne.
    func testPackCombinesWithAccentAndTranslucency() {
        var settings = AppSettings.default
        settings.themePack = "kraft"
        settings.themeAccentOverride = true
        settings.themeAccent = .violet
        settings.translucentUI = true
        let theme = OpenNOWTheme(settings: settings)
        assertColor(theme.dark.focus, 0xA78BFA, "override dark")
        assertColor(theme.light.focus, 0x7042BA, "override light")
        assertColor(theme.dark.shell, 0x211D17, "kraft shell kept")
        assertColor(theme.dark.glass, 0x211D17, alpha: 0.52, "translucent glass")
        assertColor(theme.light.glassStrong, 0xF4ECDD, alpha: 0.74, "translucent glassStrong")

        // The Theme accent swatch shows the chosen pack's own accent.
        XCTAssertEqual(ThemeAccentChoice.theme.id, "theme")
        XCTAssertEqual(ThemePack.kraft.accent(light: false).hex, 0xD3A85C)

        settings.themePack = "solarized"
        XCTAssertEqual(OpenNOWTheme(settings: settings).pack, .nocturne)
    }

    /// Choosing a pack applies its appearance and accent, as desktop `settingValues`: bone and
    /// cobalt switch Appearance to Light, the rest to Dark, and an accent override goes off.
    func testChoosingPackAppliesAppearanceAndClearsAccentOverride() {
        var settings = AppSettings.default
        settings.appTheme = .auto
        settings.accentChoice = .accent(.green)
        settings.themePackChoice = ThemePack.bone.id
        XCTAssertEqual(settings.themePack, "bone")
        XCTAssertEqual(settings.appTheme, .light)
        XCTAssertFalse(settings.themeAccentOverride)
        XCTAssertEqual(settings.accentChoice, .theme)
        assertColor(OpenNOWTheme(settings: settings).light.shell, 0xEEE7DB, "bone light shell")

        settings.accentChoice = .accent(.violet)
        settings.themePackChoice = ThemePack.kraft.id
        XCTAssertEqual(settings.themePack, "kraft")
        XCTAssertEqual(settings.appTheme, .dark)
        XCTAssertFalse(settings.themeAccentOverride)
        XCTAssertEqual(settings.themeAccent, .violet, "the stored accent stays for the next override")

        for pack in ThemePack.all {
            let desktop: AppThemeMode = pack.id == "bone" || pack.id == "cobalt" ? .light : .dark
            settings.themePackChoice = pack.id
            XCTAssertEqual(settings.appTheme, desktop, pack.id)
        }
    }

    func testPackAndTranslucencyRoundTrip() throws {
        var settings = AppSettings.default
        settings.themePack = "cobalt"
        settings.translucentUI = true
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.themePack, "cobalt")
        XCTAssertTrue(decoded.translucentUI)
    }

    /// Every pack tile is a ≥ 56 pt choice (≥ 44 pt target) at every text size, and the two-column
    /// picker fits a 320 pt-wide form row.
    func testThemePackTilesKeepTargetsAndFit() {
        func fitted<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize,
                             sizeClass: UserInterfaceSizeClass = .compact) -> CGSize {
            let host = UIHostingController(rootView: view
                .environment(\.openNowTheme, .standard)
                .environment(\.horizontalSizeClass, sizeClass)
                .environment(\.dynamicTypeSize, size))
            return host.sizeThatFits(in: CGSize(width: width, height: 4_000))
        }

        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge, .accessibility3] {
            for pack in ThemePack.all {
                let tile = fitted(OpenNOWThemePackTile(pack: pack, isSelected: pack == .nocturne) {}
                    .frame(width: 150), width: 150, size: size)
                XCTAssertGreaterThanOrEqual(tile.height, 56, "\(pack.id) at \(size)")
            }
            let picker = fitted(OpenNOWThemePackPicker(selection: .constant("kraft")), width: 288, size: size)
            XCTAssertLessThanOrEqual(picker.width, 288, "picker width at \(size)")
            // Four rows of two, or eight rows of one at accessibility sizes, each at least 56 pt.
            let rows: CGFloat = size.isAccessibilitySize ? 8 : 4
            XCTAssertGreaterThanOrEqual(picker.height, rows * 56 + (rows - 1) * 8, "picker height at \(size)")
        }
    }

    /// In console Settings the pack tiles open Interface › Appearance as D-pad stops, and A on
    /// one makes the same choice as a tap: the pack, its appearance and its own accent.
    func testConsoleSettingsReachPackTiles() async throws {
        let store = OpenNOWStore()
        store.settings.themePack = ThemePack.nocturne.id
        store.settings.appTheme = .light
        store.settings.accentChoice = .accent(.green)
        let navigator = ConsoleFocusNavigator()
        let model = ConsoleSettingsModel()
        model.category = .interface
        let view = ConsoleShellView(page: .constant(.settings), controllers: ConsoleControllerStatus(preview: true),
                                    navigator: navigator, home: ConsoleHomeModel(), settings: model, onTouchMode: {})
            .environmentObject(store)
            .environmentObject(CatalogControllerShortcutCoordinator())
            .openNowTheme(store.settings)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1_180, height: 820)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previousKeyWindow?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(700))

        let rows = navigator.reachableIDs(inGroup: ConsoleSettingsModel.rowsGroup)
        XCTAssertGreaterThan(rows.count, ThemePack.all.count, "the pack tiles lead the Appearance rows")
        let kraft = rows[ThemePack.all.firstIndex(of: .kraft)!]
        navigator.requestFocus(kraft)
        XCTAssertEqual(navigator.focusedID, kraft)
        navigator.activate()
        XCTAssertEqual(store.settings.themePack, ThemePack.kraft.id)
        XCTAssertEqual(store.settings.appTheme, .dark)
        XCTAssertFalse(store.settings.themeAccentOverride)
    }
}
