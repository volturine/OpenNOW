import GameController
import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3b: the console shell's chrome and the console component variants.
@MainActor
final class ConsoleChromeTests: XCTestCase {
    private func fittingSize<V: View>(_ view: V, metrics: ConsoleMetrics = .pad, width: CGFloat = 1_000,
                                      dynamicType: DynamicTypeSize = .large) -> CGSize {
        let root = view
            .environment(\.openNowTheme, .standard)
            .environment(\.openNowShellMode, .console)
            .environment(\.openNowConsoleMetrics, metrics)
            .environment(\.dynamicTypeSize, dynamicType)
        return UIHostingController(rootView: root).sizeThatFits(in: CGSize(width: width, height: 2_000))
    }

    // MARK: Status chip

    func testStatusChipNamesTheRegionAndNeverShowsPing() {
        let regions = [StreamRegion(name: "Frankfurt", url: "https://eu-central.example"),
                       StreamRegion(name: "London", url: "https://eu-west.example")]
        XCTAssertEqual(StreamRegion.displayName(preferred: "", in: regions), "Automatic region")
        XCTAssertEqual(StreamRegion.displayName(preferred: "  ", in: regions), "Automatic region")
        XCTAssertEqual(StreamRegion.displayName(preferred: "https://eu-west.example", in: regions), "London")
        XCTAssertEqual(StreamRegion.displayName(preferred: "https://gone.example", in: regions), "Saved region")

        let date = Date(timeIntervalSince1970: 0)
        for region in ["Automatic region", "Frankfurt"] {
            for battery in [nil, 82] as [Int?] {
                let summary = ConsoleStatusChip.accessibilitySummary(region: region, date: date, battery: battery)
                XCTAssertTrue(summary.hasPrefix(region + ", "), summary)
                XCTAssertFalse(summary.contains(" ms"), "no ping: \(summary)")
                XCTAssertEqual(summary.contains("Controller battery 82%"), battery != nil, summary)
            }
        }
        // The details panel names the region the same way.
        var settings = AppSettings.default
        settings.preferredRegion = ""
        XCTAssertEqual(GameDetailsLaunchRequests(settings: settings, membershipTier: nil, regions: regions).region,
                       "Automatic region")
    }

    func testBatteryIsReportedOnlyWhenKnown() {
        XCTAssertNil(ConsoleControllerStatus.percent(level: 0, state: .unknown))
        XCTAssertNil(ConsoleControllerStatus.percent(level: 0.6, state: .unknown))
        XCTAssertEqual(ConsoleControllerStatus.percent(level: 0.82, state: .discharging), 82)
        XCTAssertEqual(ConsoleControllerStatus.percent(level: 1.2, state: .full), 100)
        XCTAssertEqual(ConsoleControllerStatus.percent(level: 0.15, state: .charging), 15)
        XCTAssertTrue(ConsoleControllerStatus(preview: true).isConnected)
    }

    // MARK: Hints

    func testHintsAreHiddenWithoutAController() {
        for page in ConsolePage.allCases {
            let hidden = ConsoleShellView.hints(for: page, controllerConnected: false)
            XCTAssertTrue(hidden.left.isEmpty && hidden.right.isEmpty, "\(page)")
            let shown = ConsoleShellView.hints(for: page, controllerConnected: true)
            XCTAssertFalse(shown.left.isEmpty || shown.right.isEmpty, "\(page)")
        }
        // Desktop's map (§5.5).
        let home = ConsoleShellView.hints(for: .home, controllerConnected: true)
        XCTAssertEqual(home.left, [OpenNOWHint(.y, "Search")])
        XCTAssertEqual(home.right, [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")])
        XCTAssertEqual(ConsoleShellView.hints(for: .library, controllerConnected: true).left, [OpenNOWHint(.view, "Search")])
        XCTAssertEqual(ConsoleShellView.hints(for: .store, controllerConnected: true).right, [OpenNOWHint(.a, "Details")])
        XCTAssertEqual(ConsoleShellView.hints(for: .details, controllerConnected: true).right,
                       [OpenNOWHint(.y, "Add to favourites"), OpenNOWHint(.a, "Play")])
    }

    func testGlyphsFallBackToBundledKenneyPrompts() {
        for button in ControllerButton.allCases {
            XCTAssertEqual(ControllerGlyphSet.kenney.source(for: button), .asset(button.kenneyAsset))
            XCTAssertNotNil(UIImage(named: button.kenneyAsset), button.kenneyAsset)
        }
        let dualSense = ControllerGlyphSet(symbols: [.a: "xmark.circle"])
        XCTAssertEqual(dualSense.source(for: .a), .symbol("xmark.circle"))
        XCTAssertEqual(dualSense.source(for: .b), .asset("KenneyB"))
    }

    // MARK: Layout

    func testMarginsRespectTheSafeArea() {
        // iPhone in landscape: the Dynamic Island side and the home indicator win over the margin.
        let phone = ConsoleMetrics.phone.insets(safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62))
        XCTAssertEqual(phone.leading, 62)
        XCTAssertEqual(phone.trailing, 62)
        XCTAssertEqual(phone.top, 18)
        XCTAssertEqual(phone.bottom, 30)
        let bare = ConsoleMetrics.phone.insets(safeArea: EdgeInsets())
        XCTAssertEqual(bare.leading, 32)
        let pad = ConsoleMetrics.pad.insets(safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0))
        XCTAssertEqual(pad.leading, 45)
        XCTAssertEqual(pad.top, 25)
        XCTAssertEqual(pad.bottom, 42)
        XCTAssertEqual(ConsoleMetrics.pad.squareTile, 124)
        XCTAssertEqual(ConsoleMetrics.pad.tilePitch, 134)
        XCTAssertEqual(ConsoleMetrics.phone.squareTile, 92)
        XCTAssertEqual(ConsoleMetrics.phone.tilePitch, 100)
        XCTAssertEqual(ConsoleMetrics.pad.wideTile, 258)
    }

    func testNavPillFitsBetweenTheHints() {
        // The nav pill fits an iPhone in landscape with room for a hint group on each side.
        for metrics in [ConsoleMetrics.phone, .pad] {
            let pill = fittingSize(OpenNOWConsoleNavPill(selection: .settings, showsShoulderGlyphs: true,
                                                          onSelect: { _ in }, onTouchMode: {}), metrics: metrics)
            XCTAssertGreaterThanOrEqual(pill.height, OpenNOWSpacing.hitTarget)
            XCTAssertEqual(pill.height, metrics.navPillHeight, accuracy: 0.5)
            if !metrics.isPad {
                // 956 pt wide minus two 62 pt safe areas, minus the widest hints (Home's right group).
                let hints = fittingSize(OpenNOWHintGroup(hints: ConsolePage.home.defaultHints.right), metrics: metrics)
                XCTAssertLessThanOrEqual(pill.width + 2 * (hints.width + 16), 956 - 2 * 62)
            }
        }
    }

    func testConsoleComponentHitTargets() {
        let games = OpenNOWStore.debugStorePreviewGames
        for metrics in [ConsoleMetrics.phone, .pad] {
            for size in [DynamicTypeSize.xSmall, .large, .accessibility3] {
                let tile = fittingSize(OpenNOWGameTile(kind: .game(games[0])) {}, metrics: metrics, dynamicType: size)
                XCTAssertEqual(tile.width, metrics.squareTile, accuracy: 0.5)
                XCTAssertEqual(tile.height, metrics.squareTile, accuracy: 0.5)
                let wide = fittingSize(OpenNOWGameTile(kind: .game(games[0]), size: .wide) {}, metrics: metrics)
                XCTAssertEqual(wide.width, metrics.wideTile, accuracy: 0.5)
                let add = fittingSize(OpenNOWGameTile(kind: .add, size: .wide) {}, metrics: metrics)
                XCTAssertEqual(add.width, metrics.squareTile, accuracy: 0.5, "the Add tile is always square")

                let row = fittingSize(OpenNOWListRow(title: "Stream", summary: "Resolution", systemImage: "display",
                                                     iconTint: .focus, consoleFocus: .focused) {},
                                      metrics: metrics, width: 500, dynamicType: size)
                XCTAssertGreaterThanOrEqual(row.height, max(OpenNOWSpacing.hitTarget, metrics.rowMinHeight))

                let toggle = fittingSize(Toggle("T", isOn: .constant(true)).toggleStyle(.openNowSwitchOnly),
                                         metrics: metrics, dynamicType: size)
                XCTAssertGreaterThanOrEqual(toggle.width, 56)
                XCTAssertGreaterThanOrEqual(toggle.height, OpenNOWSpacing.hitTarget)

                let segment = fittingSize(OpenNOWSegmented(selection: .constant(1), options: [
                    OpenNOWOption(value: 1, label: "30"), OpenNOWOption(value: 2, label: "60"),
                ]), metrics: metrics, width: 400, dynamicType: size)
                XCTAssertGreaterThanOrEqual(segment.height, OpenNOWSpacing.hitTarget)

                let profile = fittingSize(ConsoleProfileChip(summary: OpenNOWProfileSummary(name: "Player", tier: "ULTIMATE")),
                                          metrics: metrics, dynamicType: size)
                XCTAssertGreaterThanOrEqual(profile.height, OpenNOWSpacing.hitTarget)
                let status = fittingSize(ConsoleStatusChip(region: "Automatic region", battery: 50,
                                                           now: Date(timeIntervalSince1970: 0)),
                                         metrics: metrics, dynamicType: size)
                XCTAssertGreaterThanOrEqual(status.height, OpenNOWSpacing.hitTarget)
            }
        }
    }

    func testFocusFrameStates() {
        XCTAssertFalse(OpenNOWConsoleFocus.idle.isHighlighted)
        XCTAssertTrue(OpenNOWConsoleFocus.focused.isHighlighted)
        XCTAssertTrue(OpenNOWConsoleFocus.parked.isHighlighted)
        XCTAssertEqual(OpenNOWRadius.squareTile(isPad: true, focused: false), 18)
        XCTAssertEqual(OpenNOWRadius.squareTile(isPad: false, focused: true), 17)
        // The frame never changes the size of what it frames.
        let plain = fittingSize(Color.red.frame(width: 100, height: 60))
        for focus in [OpenNOWConsoleFocus.idle, .focused, .parked] {
            let framed = fittingSize(Color.red.frame(width: 100, height: 60).openNowFocusFrame(radius: 12, focus: focus))
            XCTAssertEqual(framed, plain, "\(focus)")
        }
    }
}
