import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3g: console Settings: the sections pane, the controller map between the two panes, the
/// choice and confirmation sheets, and the rows written through the same bindings as touch.
@MainActor
final class ConsoleSettingsTests: XCTestCase {
    private static let settingsKey = "OpenNOW.iOS.settings"
    private var savedSettings: Data?

    override func setUp() {
        super.setUp()
        // The store saves what these tests change; keep the host app's own settings.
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

    private typealias Model = ConsoleSettingsModel

    // MARK: Sections

    func testSectionsFollowTheLandingWithDesktopColours() {
        XCTAssertEqual(Model.sections, [.account] + SettingsCategory.landing)
        XCTAssertEqual(Model.sections.map(\.title),
                       ["Account", "Stream", "Input", "Interface", "General", "Advanced", "About"])
        XCTAssertEqual(Model.sections.map(Model.tint), [.violet, .focus, .mint, .face, .yellow, .advanced, .neutral])
        // Advanced is desktop's "#252A35", the `cartOther` constant, in both appearances.
        for scheme in [ColorScheme.dark, .light] {
            XCTAssertEqual(OpenNOWTheme().tokens(for: scheme).cartOther.hex, 0x252A35)
        }
        XCTAssertEqual(Model.section(of: Model.sectionID(.interface)), .interface)
        XCTAssertNil(Model.section(of: Model.newRowID()))
        XCTAssertTrue(Model.isRow(Model.newRowID()))
        XCTAssertTrue(Model.isRow(Model.backFocusID))
    }

    func testOptionsStepOverLockedValuesAndStopAtTheEnds() {
        let options = [OpenNOWOption(value: "a", label: "A"), OpenNOWOption(value: "b", label: "B", isEnabled: false),
                       OpenNOWOption(value: "c", label: "C")]
        XCTAssertEqual(Model.step("a", in: options, by: 1), "c", "a locked option is stepped over")
        XCTAssertEqual(Model.step("c", in: options, by: -1), "a")
        XCTAssertNil(Model.step("c", in: options, by: 1), "no wrap past the end, as desktop's stepRow")
        XCTAssertNil(Model.step("a", in: options, by: -1))
    }

    // MARK: Controller map

    /// Sections on the left; three rows on the right, the second far below the first, so the
    /// sections are nearer to it than the next row is; the third row adjusts.
    private func layOut(_ navigator: ConsoleFocusNavigator, adjusted: @escaping (Int) -> Void,
                        toggled: @escaping () -> Void, model: Model) {
        var frames: [ConsoleFocusFrame] = []
        for (index, category) in Model.sections.enumerated() {
            let id = Model.sectionID(category)
            frames.append(ConsoleFocusFrame(id: id, region: .page,
                                            rect: CGRect(x: 0, y: CGFloat(index) * 48, width: 240, height: 44),
                                            group: Model.sectionsGroup))
            navigator.register(id, onActivate: { model.enterRows(navigator: navigator) })
        }
        let rows = ["settings.row.a", "settings.row.b", "settings.row.c"]
        for (index, id) in rows.enumerated() {
            frames.append(ConsoleFocusFrame(id: id, region: .page,
                                            rect: CGRect(x: 270, y: [0, 400, 470][index], width: 700, height: 60),
                                            group: Model.rowsGroup))
        }
        navigator.register(rows[0], onActivate: toggled)
        navigator.register(rows[1], onActivate: {})
        navigator.register(rows[2], onActivate: {}, onAdjust: adjusted)
        frames.append(ConsoleFocusFrame(id: ConsolePage.settings.pillFocusID, region: .pill,
                                        rect: CGRect(x: 400, y: 700, width: 44, height: 44)))
        navigator.sync(frames, page: ConsolePage.settings.rawValue, pillHome: ConsolePage.settings.pillFocusID)
    }

    func testDPadMovesBetweenThePanesAsDesktop() {
        let navigator = ConsoleFocusNavigator()
        let model = Model()
        var adjustments: [Int] = []
        var toggles = 0
        navigator.requestGroupFocus(Model.rowsGroup)
        layOut(navigator, adjusted: { adjustments.append($0) }, toggled: { toggles += 1 }, model: model)
        XCTAssertEqual(navigator.focusedID, "settings.row.a", "the rows open focused")
        XCTAssertEqual(model.hints(navigator: navigator).left.map(\.label), ["Sections"])
        XCTAssertEqual(model.hints(navigator: navigator).right.map(\.label), ["Select"])

        navigator.activate()
        XCTAssertEqual(toggles, 1, "A selects the row")

        // Down stays in the rows pane although a section is nearer.
        XCTAssertTrue(model.move(.down, navigator: navigator))
        XCTAssertEqual(navigator.focusedID, "settings.row.b")
        XCTAssertTrue(model.move(.down, navigator: navigator))
        XCTAssertEqual(navigator.focusedID, "settings.row.c")

        // Left and Right adjust a value and keep focus.
        XCTAssertTrue(model.move(.right, navigator: navigator))
        XCTAssertTrue(model.move(.left, navigator: navigator))
        XCTAssertEqual(adjustments, [1, -1])
        XCTAssertEqual(navigator.focusedID, "settings.row.c")

        // Left on a row without a value goes to the selected section; B there is Back.
        XCTAssertTrue(model.move(.up, navigator: navigator))
        XCTAssertTrue(model.move(.left, navigator: navigator))
        XCTAssertEqual(navigator.focusedID, Model.sectionID(.stream))
        XCTAssertEqual(model.hints(navigator: navigator).left.map(\.label), ["Back"])
        XCTAssertFalse(model.back(navigator: navigator), "B on the sections leaves Settings")

        // Up and down choose the section as they go.
        XCTAssertTrue(model.move(.down, navigator: navigator))
        XCTAssertEqual(model.category, .input)
        XCTAssertEqual(navigator.focusedID, Model.sectionID(.input))
        XCTAssertTrue(model.move(.up, navigator: navigator))
        XCTAssertTrue(model.move(.up, navigator: navigator))
        XCTAssertEqual(model.category, .account)
        XCTAssertTrue(model.move(.up, navigator: navigator), "the top section stays")
        XCTAssertEqual(navigator.focusedID, Model.sectionID(.account))

        // Right (or A) goes back to the row focus left.
        model.category = .stream
        navigator.requestFocus(Model.sectionID(.stream))
        model.focusSections(navigator: navigator)
        XCTAssertTrue(model.move(.right, navigator: navigator))
        XCTAssertEqual(navigator.focusedID, "settings.row.a")
        navigator.requestFocus("settings.row.b")
        XCTAssertTrue(model.back(navigator: navigator), "B on the rows goes to the sections")
        XCTAssertEqual(navigator.focusedID, Model.sectionID(.stream))
        navigator.activate()
        XCTAssertEqual(navigator.focusedID, "settings.row.b", "A returns to the row B left")

        // Down past the last section is the nav pill's, as on every page.
        navigator.requestFocus(Model.sectionID(.about))
        XCTAssertFalse(model.move(.down, navigator: navigator))
        navigator.move(.down)
        XCTAssertEqual(navigator.region, .pill)
    }

    // MARK: Sheets

    func testChoiceSheetWritesTheChosenValueAndSkipsLockedOnes() {
        let model = Model()
        var value = 60
        let binding = Binding(get: { value }, set: { value = $0 })
        let options = [OpenNOWOption(value: 30, label: "30"), OpenNOWOption(value: 60, label: "60"),
                       OpenNOWOption(value: 120, label: "120", isEnabled: false)]
        model.presentChoice(title: "Frame Rate", selection: binding, options: options)
        XCTAssertEqual(model.sheetFocusID, Model.choiceFocusID(1), "focus starts on the current value")
        model.choose(2)
        XCTAssertEqual(value, 60, "a locked option cannot be chosen")
        XCTAssertNotNil(model.sheet)
        model.choose(0)
        XCTAssertEqual(value, 30)
        XCTAssertNil(model.sheet, "choosing closes the sheet")
    }

    func testConfirmationRunsOnlyWhenConfirmed() {
        let model = Model()
        var resets = 0
        model.presentConfirmation(.init(title: "Reset settings?", actionTitle: "Reset Settings") { resets += 1 })
        XCTAssertEqual(model.sheetFocusID, Model.confirmCancelFocusID, "Cancel first")
        model.closeSheet()
        XCTAssertEqual(resets, 0)
        model.presentConfirmation(.init(title: "Reset settings?", actionTitle: "Reset Settings") { resets += 1 })
        model.confirm()
        XCTAssertEqual(resets, 1)
        XCTAssertNil(model.sheet)
    }

    func testSubpageBGoesBackToItsRow() {
        let navigator = ConsoleFocusNavigator()
        let model = Model()
        layOut(navigator, adjusted: { _ in }, toggled: {}, model: model)
        navigator.requestFocus("settings.row.b")
        model.openSubpage(title: "Stats Metrics", navigator: navigator) { AnyView(EmptyView()) }
        XCTAssertEqual(model.hints(navigator: navigator).left.map(\.label), ["Back"])
        XCTAssertTrue(model.back(navigator: navigator))
        XCTAssertNil(model.subpage)
        XCTAssertEqual(navigator.focusedID, "settings.row.b")
        model.openSubpage(title: "Decoders", navigator: navigator) { AnyView(EmptyView()) }
        model.select(.about)
        XCTAssertNil(model.subpage, "choosing a section leaves the subpage")
    }

    // MARK: Rows

    /// The real Stream page in the console shell: every Quality row is a D-pad stop, and Left,
    /// Right and A write what the touch controls write.
    func testQualityRowsAreReachableAndWriteTheTouchValues() async throws {
        let store = OpenNOWStore()
        store.settings.streamPreset = .recommended
        store.settings.preferredAspectRatio = "16:9"
        store.settings.preferredFPS = 60
        store.settings.preferredQuality = "Balanced"
        store.settings.maxBitrateMbps = 0
        store.settings.streamerPreferences.stretchStreamToFill = false
        let navigator = ConsoleFocusNavigator()
        let model = Model()
        model.category = .stream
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

        let rows = navigator.reachableIDs(inGroup: Model.rowsGroup)
        // Five preset tiles, Aspect Ratio, Resolution, Frame Rate, Quality, Max Bitrate and
        // Stretch to Fill come before the Video page.
        XCTAssertGreaterThan(rows.count, 11)
        XCTAssertEqual(navigator.focusedID, rows.first, "the rows open focused")
        let quality = Array(rows.prefix(11))

        // The D-pad reaches every one of them.
        var visited: Set<String> = [try XCTUnwrap(navigator.focusedID)]
        for _ in 0..<14 {
            _ = model.move(.down, navigator: navigator)
            if let id = navigator.focusedID { visited.insert(id) }
            try await Task.sleep(for: .milliseconds(30))
        }
        // With two columns of preset tiles (regular width), Right reaches the second column.
        for (index, tile) in quality.prefix(5).enumerated() where index > 0 && !visited.contains(tile) {
            focus(quality[index - 1], navigator)
            _ = model.move(.right, navigator: navigator)
            if let id = navigator.focusedID { visited.insert(id) }
        }
        XCTAssertTrue(Set(quality).isSubset(of: visited), "every Quality row is reachable by D-pad")

        // Frame Rate: Left writes 30 and makes the preset Custom, as tapping 30 does.
        focus(quality[7], navigator)
        XCTAssertTrue(model.move(.left, navigator: navigator))
        XCTAssertEqual(store.settings.preferredFPS, 30)
        XCTAssertEqual(store.settings.streamPreset, .custom)
        XCTAssertEqual(navigator.focusedID, quality[7], "adjusting keeps focus")

        // Quality: Right steps to the next segment.
        focus(quality[8], navigator)
        _ = model.move(.right, navigator: navigator)
        XCTAssertEqual(store.settings.preferredQuality, "Data Saver")

        // Max Bitrate: Right takes the next rung of the touch slider's ladder.
        focus(quality[9], navigator)
        _ = model.move(.right, navigator: navigator)
        XCTAssertEqual(store.settings.maxBitrateMbps, SettingsStreamQualityOptions.bitrates[1])

        // Stretch to Fill: A switches it.
        focus(quality[10], navigator)
        navigator.activate()
        XCTAssertTrue(store.settings.streamerPreferences.stretchStreamToFill)

        // A preset tile: A chooses it.
        focus(quality[1], navigator)
        navigator.activate()
        XCTAssertEqual(store.settings.streamPreset, StreamPreset.allCases[1])

        // Aspect Ratio: A lists the ratios; choosing one writes it.
        focus(quality[5], navigator)
        navigator.activate()
        guard case .choice(let choice) = model.sheet else { return XCTFail("A opens the choices") }
        XCTAssertEqual(choice.options.map(\.label), SettingsStreamQualityOptions.aspectRatios)
        let index = try XCTUnwrap(SettingsStreamQualityOptions.aspectRatios.firstIndex(of: "21:9"))
        model.choose(index)
        XCTAssertEqual(store.settings.preferredAspectRatio, "21:9")
    }

    /// Focuses a laid-out row, failing when it is not there.
    private func focus(_ id: String, _ navigator: ConsoleFocusNavigator, line: UInt = #line) {
        navigator.requestFocus(id)
        XCTAssertEqual(navigator.focusedID, id, "the row is laid out", line: line)
    }

    // MARK: Rendering

    func testSettingsRenderInTheShell() {
        let store = OpenNOWStore()
        for category in Model.sections {
            for size in [CGSize(width: 1_376, height: 1_032), CGSize(width: 874, height: 402)] {
                let model = Model()
                model.category = category
                if category == .general {
                    model.presentConfirmation(.init(title: "Reset settings?", actionTitle: "Reset Settings") {})
                }
                let view = ConsoleShellView(page: .constant(.settings), controllers: ConsoleControllerStatus(preview: true),
                                            navigator: ConsoleFocusNavigator(), home: ConsoleHomeModel(),
                                            settings: model, onTouchMode: {})
                    .environmentObject(store)
                    .environmentObject(CatalogControllerShortcutCoordinator())
                    .openNowTheme(store.settings)
                let host = UIHostingController(rootView: view)
                host.view.frame = CGRect(origin: .zero, size: size)
                host.view.layoutIfNeeded()
                XCTAssertEqual(host.view.bounds.size, size)
            }
        }
    }
}
