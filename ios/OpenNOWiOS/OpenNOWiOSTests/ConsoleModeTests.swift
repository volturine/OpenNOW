import SwiftUI
import XCTest
@testable import OpenNOWiOS

/// Step 3c: console mode's settings, the rules for entering and leaving it, the controller input
/// and the console focus engine.
@MainActor
final class ConsoleModeTests: XCTestCase {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    private func controller(_ options: ConsoleModeController.Options, clock: Clock = Clock()) -> ConsoleModeController {
        let mode = ConsoleModeController { clock.now }
        mode.considerStartup(options)
        return mode
    }

    // MARK: Settings

    func testConsoleModeDefaultsOff() throws {
        for settings in [AppSettings.default,
                         try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))] {
            XCTAssertFalse(settings.launchInConsoleMode)
            XCTAssertFalse(settings.switchToConsoleOnPad)
            XCTAssertTrue(settings.leaveConsoleOnTouch)
        }
        let mode = controller(ConsoleModeController.Options(AppSettings.default))
        XCTAssertFalse(mode.prefersConsole, "the touch shell by default")
        XCTAssertFalse(mode.noteControllerInput(), "no automatic entry by default")
        XCTAssertFalse(mode.prefersConsole)
    }

    func testConsoleHomeMigration() throws {
        func decode(_ json: String) throws -> AppSettings {
            try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try decode(#"{"consoleHomeEnabled":true}"#).launchInConsoleMode,
                      "Console Home on becomes Start in console mode")
        XCTAssertFalse(try decode(#"{"consoleHomeEnabled":false}"#).launchInConsoleMode)
        XCTAssertFalse(try decode(#"{"consoleHomeEnabled":true,"launchInConsoleMode":false}"#).launchInConsoleMode,
                       "the new key wins once it exists")

        var settings = try decode(#"{"consoleHomeEnabled":true,"switchToConsoleOnPad":true,"leaveConsoleOnTouch":false}"#)
        XCTAssertTrue(settings.switchToConsoleOnPad)
        XCTAssertFalse(settings.leaveConsoleOnTouch)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        XCTAssertNil(encoded["consoleHomeEnabled"], "the retired key is not written again")
        XCTAssertEqual(encoded["launchInConsoleMode"] as? Bool, true)
        settings.launchInConsoleMode = false
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(roundTrip.launchInConsoleMode, "turning it off sticks")
    }

    func testConsoleModePageIsUnderInterfaceAndSearchable() {
        XCTAssertTrue(SettingsCategory.interface.pages.contains(.consoleMode))
        for query in ["console", "controller", "couch"] {
            XCTAssertTrue(SettingsPage.consoleMode.matches(query), query)
        }
        XCTAssertFalse(SettingsPage.catalog.matches("console"), "the old Console Home toggle has moved")
    }

    // MARK: Entering and leaving

    func testStartInConsoleModeAppliesOnceAtLaunch() {
        let mode = controller(.init(launchInConsoleMode: true))
        XCTAssertTrue(mode.prefersConsole)
        mode.choose(console: false)
        mode.considerStartup(.init(launchInConsoleMode: true))
        XCTAssertFalse(mode.prefersConsole, "launch is considered once; a later rebuild of the shell does not re-enter")
    }

    func testConsoleEntryIgnoresConnectionAndStream() {
        // A connection, or a controller that is already held, is a baseline and never input.
        var sampler = ConsoleInputSampler()
        XCTAssertEqual(sampler.sample(ConsolePadState(buttons: [.a], direction: .down), at: 0), [])
        XCTAssertEqual(sampler.sample(ConsolePadState(buttons: [.a], direction: .down), at: 1), [],
                       "held from the connection, it must be let go first")
        XCTAssertEqual(sampler.sample(ConsolePadState(), at: 1.1), [])
        XCTAssertEqual(sampler.sample(ConsolePadState(buttons: [.a]), at: 1.2), [.press(.a)])

        let clock = Clock()
        let mode = controller(.init(switchToConsoleOnPad: true), clock: clock)
        XCTAssertFalse(mode.prefersConsole, "connecting alone does not enter")

        mode.setStreaming(true)
        XCTAssertFalse(mode.noteControllerInput())
        XCTAssertFalse(mode.prefersConsole, "input during a stream does not enter")
        mode.setStreaming(false)

        mode.noteTouch(consoleShown: false)
        clock.now += 29
        XCTAssertFalse(mode.noteControllerInput())
        XCTAssertFalse(mode.prefersConsole, "input within 30 s of a touch does not enter")
        clock.now += 2
        XCTAssertTrue(mode.noteControllerInput())
        XCTAssertTrue(mode.prefersConsole, "input 31 s after the touch enters")
    }

    func testLeaveOnTouch() {
        let mode = controller(.init(launchInConsoleMode: true))
        mode.noteTouch(consoleShown: false)
        XCTAssertTrue(mode.prefersConsole, "a touch while the touch shell shows (iPhone portrait) leaves the mode be")
        mode.noteTouch(consoleShown: true)
        XCTAssertFalse(mode.prefersConsole, "a touch on the console shell leaves it")

        let kept = controller(.init(launchInConsoleMode: true, leaveConsoleOnTouch: false))
        kept.noteTouch(consoleShown: true)
        XCTAssertTrue(kept.prefersConsole, "with the option off, touch does not leave")

        let clock = Clock()
        let auto = controller(.init(switchToConsoleOnPad: true), clock: clock)
        XCTAssertTrue(auto.noteControllerInput())
        auto.noteTouch(consoleShown: true)
        XCTAssertFalse(auto.prefersConsole, "touch also leaves automatic entry")
        clock.now += 31
        XCTAssertTrue(auto.noteControllerInput())
        XCTAssertTrue(auto.prefersConsole, "and the controller can bring it back after the grace")

        let explicit = controller(.init())
        explicit.choose(console: true)
        explicit.noteTouch(consoleShown: true)
        XCTAssertTrue(explicit.prefersConsole, "an explicit choice holds through touch, as on desktop")
        explicit.choose(console: false)
        XCTAssertFalse(explicit.prefersConsole)
    }

    func testExplicitTouchModeHoldsUntilAutomaticSwitchingIsTurnedOnAgain() {
        let clock = Clock()
        let mode = controller(.init(switchToConsoleOnPad: true), clock: clock)
        mode.noteControllerInput()
        mode.choose(console: false)
        clock.now += 60
        XCTAssertFalse(mode.noteControllerInput(), "the pill's Touch mode holds")
        mode.update(.init(switchToConsoleOnPad: false))
        mode.update(.init(switchToConsoleOnPad: true))
        XCTAssertTrue(mode.noteControllerInput(), "turning automatic switching on is a fresh opt-in")
        XCTAssertTrue(mode.prefersConsole)
        mode.update(.init(switchToConsoleOnPad: false))
        XCTAssertFalse(mode.prefersConsole, "turning it off drops the controller's request")
    }

    func testExplicitChoiceIsSavedAsStartInConsoleMode() {
        // Desktop's requestConsoleSurface: every explicit switch saves launchInConsoleMode.
        var settings = AppSettings.default
        let mode = controller(ConsoleModeController.Options(settings))
        mode.choose(console: true, saving: &settings)
        XCTAssertTrue(mode.prefersConsole)
        XCTAssertTrue(settings.launchInConsoleMode, "choosing console mode is remembered")
        XCTAssertEqual(mode.options, ConsoleModeController.Options(settings))
        XCTAssertTrue(controller(ConsoleModeController.Options(settings)).prefersConsole,
                      "the next launch opens in console mode")

        let relaunched = controller(ConsoleModeController.Options(settings))
        relaunched.choose(console: false, saving: &settings)
        XCTAssertFalse(relaunched.prefersConsole)
        XCTAssertFalse(settings.launchInConsoleMode, "choosing touch mode is remembered")
        XCTAssertFalse(controller(ConsoleModeController.Options(settings)).prefersConsole,
                       "the next launch opens in touch mode")
    }

    func testChangingStartInConsoleModeSwitchesAtOnce() {
        let mode = controller(.init())
        mode.update(.init(launchInConsoleMode: true))
        XCTAssertTrue(mode.prefersConsole, "turning it on in Settings enters console mode now")
        mode.noteTouch(consoleShown: true)
        XCTAssertTrue(mode.prefersConsole, "it is an explicit choice, so touch does not leave")
        mode.update(.init(launchInConsoleMode: false))
        XCTAssertFalse(mode.prefersConsole, "turning it off returns to touch mode now")

        let started = controller(.init(launchInConsoleMode: true))
        started.update(.init(launchInConsoleMode: true, leaveConsoleOnTouch: true))
        started.noteTouch(consoleShown: true)
        XCTAssertFalse(started.prefersConsole, "an unchanged setting is not a new choice; launch entry still leaves on touch")
    }

    func testEligibilityIsIPadOrIPhoneInLandscape() {
        XCTAssertTrue(ConsoleModeController.isEligible(idiom: .pad, verticalSizeClass: .regular))
        XCTAssertTrue(ConsoleModeController.isEligible(idiom: .pad, verticalSizeClass: .compact))
        XCTAssertTrue(ConsoleModeController.isEligible(idiom: .phone, verticalSizeClass: .compact))
        XCTAssertFalse(ConsoleModeController.isEligible(idiom: .phone, verticalSizeClass: .regular))
        XCTAssertFalse(ConsoleModeController.isEligible(idiom: .phone, verticalSizeClass: nil))
    }

    // MARK: Controller input

    func testStickDeadZoneAndDominantAxis() {
        XCTAssertNil(ConsolePadState.direction(x: 0.49, y: -0.3))
        XCTAssertEqual(ConsolePadState.direction(x: 0.6, y: 0.2), .right)
        XCTAssertEqual(ConsolePadState.direction(x: -0.5, y: 0), .left)
        XCTAssertEqual(ConsolePadState.direction(x: 0.3, y: 0.7), .up, "GameController's +y is up")
        XCTAssertEqual(ConsolePadState.direction(x: -0.2, y: -1), .down)
        let merged = ConsolePadState(buttons: [.a]).merged(with: ConsolePadState(buttons: [.lb], direction: .left))
        XCTAssertEqual(merged, ConsolePadState(buttons: [.a, .lb], direction: .left))
    }

    func testHeldDirectionRepeatsAfter350ThenEvery90Milliseconds() {
        var sampler = ConsoleInputSampler()
        _ = sampler.sample(ConsolePadState(), at: 0)
        let right = ConsolePadState(direction: .right)
        XCTAssertEqual(sampler.sample(right, at: 1), [.move(.right)])
        XCTAssertEqual(sampler.sample(right, at: 1.2), [])
        XCTAssertEqual(sampler.sample(right, at: 1.349), [])
        XCTAssertEqual(sampler.sample(right, at: 1.351), [.move(.right)])
        XCTAssertEqual(sampler.sample(right, at: 1.4), [])
        XCTAssertEqual(sampler.sample(right, at: 1.441), [.move(.right)])
        XCTAssertEqual(sampler.sample(right, at: 1.531), [.move(.right)])
        XCTAssertEqual(sampler.sample(right, at: 5), [.move(.right)], "a stall moves once, not in a burst")
        XCTAssertEqual(sampler.sample(right, at: 5.01), [])
        XCTAssertEqual(sampler.sample(ConsolePadState(direction: .down), at: 5.02), [.move(.down)],
                       "a new direction moves at once")
        XCTAssertEqual(sampler.sample(ConsolePadState(buttons: [.b, .y], direction: .down), at: 5.03),
                       [.press(.b), .press(.y)])
        XCTAssertEqual(sampler.sample(ConsolePadState(buttons: [.b, .y]), at: 5.04), [], "release is silent")
    }

    // MARK: Focus

    private func frames(_ items: [(String, ConsoleFocusRegion, CGRect)]) -> [ConsoleFocusFrame] {
        items.map { ConsoleFocusFrame(id: $0.0, region: $0.1, rect: $0.2) }
    }

    private var homeFrames: [ConsoleFocusFrame] {
        frames([("a", .page, CGRect(x: 0, y: 0, width: 100, height: 100)),
                ("b", .page, CGRect(x: 110, y: 0, width: 100, height: 100)),
                ("c", .page, CGRect(x: 0, y: 110, width: 100, height: 100)),
                ("pill.home", .pill, CGRect(x: 0, y: 400, width: 44, height: 44)),
                ("pill.library", .pill, CGRect(x: 50, y: 400, width: 44, height: 44)),
                ("pill.touch", .pill, CGRect(x: 100, y: 400, width: 44, height: 44))])
    }

    func testFocusMovesThroughThePageThenParksOnThePill() {
        let navigator = ConsoleFocusNavigator()
        navigator.sync(homeFrames, page: "home", pillHome: "pill.home")
        XCTAssertEqual(navigator.focusedID, "a", "a page opens on its first item")
        navigator.move(.right)
        XCTAssertEqual(navigator.focusedID, "b")
        navigator.move(.down)
        XCTAssertEqual(navigator.focusedID, "c", "down takes the nearest item in the next row")
        navigator.move(.down)
        XCTAssertEqual(navigator.region, .pill)
        XCTAssertEqual(navigator.focusedID, "pill.home", "focus lands on the current page's item")
        XCTAssertEqual(navigator.focus(of: "c"), .parked)
        navigator.move(.right)
        XCTAssertEqual(navigator.focusedID, "pill.library")
        navigator.move(.down)
        XCTAssertEqual(navigator.focusedID, "pill.library", "nothing below the pill")
        navigator.move(.up)
        XCTAssertEqual(navigator.region, .page)
        XCTAssertEqual(navigator.focusedID, "c", "up takes the parked item back")
        XCTAssertEqual(navigator.focus(of: "c"), .focused)
        XCTAssertNil(navigator.parkedID)
    }

    func testEachPageRemembersItsFocus() {
        let navigator = ConsoleFocusNavigator()
        navigator.sync(homeFrames, page: "home", pillHome: "pill.home")
        navigator.move(.right)
        let library = frames([("x", .page, CGRect(x: 0, y: 0, width: 100, height: 100)),
                              ("y", .page, CGRect(x: 0, y: 110, width: 100, height: 100))])
        navigator.sync(library, page: "library", pillHome: "pill.library")
        XCTAssertEqual(navigator.focusedID, "x")
        navigator.move(.down)
        XCTAssertEqual(navigator.focusedID, "y")
        navigator.sync(homeFrames, page: "home", pillHome: "pill.home")
        XCTAssertEqual(navigator.focusedID, "b", "Home returns to its item")
        navigator.sync(library, page: "library", pillHome: "pill.library")
        XCTAssertEqual(navigator.focusedID, "y", "and Library to its own")
    }

    func testActivateAndContextReachTheFocusedItem() {
        let navigator = ConsoleFocusNavigator()
        var log: [String] = []
        let token = navigator.register("a", onActivate: { log.append("open a") }, onContext: { log.append("edit a") })
        navigator.register("b", onActivate: { log.append("open b") })
        navigator.sync(homeFrames, page: "home", pillHome: "pill.home")
        navigator.activate()
        XCTAssertTrue(navigator.context())
        navigator.move(.right)
        navigator.activate()
        XCTAssertFalse(navigator.context(), "b has no context action")
        XCTAssertEqual(log, ["open a", "edit a", "open b"])

        navigator.unregister("a", token: UUID())
        navigator.move(.left)
        navigator.activate()
        XCTAssertEqual(log.last, "open a", "a stale view's token does not remove a newer registration")
        navigator.unregister("a", token: token)
        navigator.activate()
        XCTAssertEqual(log.count, 4)
    }

    func testShoulderButtonsCycleThePrimaryPages() {
        XCTAssertEqual(ConsolePage.home.cycled(1), .library)
        XCTAssertEqual(ConsolePage.settings.cycled(1), .home, "RB wraps, as desktop's cyclePrimaryRoute")
        XCTAssertEqual(ConsolePage.home.cycled(-1), .settings)
        for tab in OpenNOWTab.allCases {
            XCTAssertEqual(ConsolePage(tab).tab, tab, "the place is kept across the shell swap")
        }
        XCTAssertEqual(ConsolePage.details.tab, .home)
    }
}
