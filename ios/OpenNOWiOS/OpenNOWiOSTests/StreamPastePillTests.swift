import Foundation
import UIKit
import XCTest
@testable import OpenNOWiOS

/// The Paste pill offered over the game after a copy: which clipboard changes it offers, when it
/// hides, that it decides without reading what was copied, and what the session report counts.
final class StreamPastePillTests: XCTestCase {
    // MARK: Offer

    func testANewCopyWithTextIsOfferedOnceAndNotAgainAfterItHides() {
        var offer = NativeStreamPasteOffer()
        XCTAssertTrue(offer.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true, now: 0))
        XCTAssertTrue(offer.isVisible)
        XCTAssertEqual(offer.handledChangeCount, 4)
        XCTAssertFalse(offer.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true, now: 1),
                       "already showing")

        for hide in [{ (o: inout NativeStreamPasteOffer) in o.hide() },
                     { (o: inout NativeStreamPasteOffer) in _ = o.expire(now: 100) },
                     { (o: inout NativeStreamPasteOffer) in _ = o.evaluate(changeCount: { 4 }, hasStrings: { true },
                                                                           allowed: false, now: 2) }] {
            var copy = offer
            hide(&copy)
            XCTAssertFalse(copy.isVisible)
            XCTAssertFalse(copy.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true, now: 3),
                           "the same change is not offered again")
            XCTAssertTrue(copy.evaluate(changeCount: { 5 }, hasStrings: { true }, allowed: true, now: 3),
                          "a new copy is")
        }
    }

    func testACopyWithoutTextIsNotOffered() {
        var offer = NativeStreamPasteOffer()
        XCTAssertFalse(offer.evaluate(changeCount: { 7 }, hasStrings: { false }, allowed: true, now: 0))
        XCTAssertFalse(offer.isVisible)
        XCTAssertNil(offer.handledChangeCount)
    }

    func testAChangeOfferedBeforeIsNotOfferedAtTheNextStreamStart() {
        var offer = NativeStreamPasteOffer(handledChangeCount: 9)
        XCTAssertFalse(offer.evaluate(changeCount: { 9 }, hasStrings: { true }, allowed: true, now: 0))
        XCTAssertTrue(offer.evaluate(changeCount: { 10 }, hasStrings: { true }, allowed: true, now: 0))
    }

    func testWhileNotAllowedItHidesAndAsksTheClipboardNothing() {
        var offer = NativeStreamPasteOffer()
        _ = offer.evaluate(changeCount: { 1 }, hasStrings: { true }, allowed: true, now: 0)
        XCTAssertFalse(offer.evaluate(changeCount: { XCTFail("change count read"); return 2 },
                                      hasStrings: { XCTFail("hasStrings read"); return true },
                                      allowed: false, now: 1))
        XCTAssertFalse(offer.isVisible)
    }

    func testHasStringsIsAskedOnlyForANewChange() {
        var offer = NativeStreamPasteOffer(handledChangeCount: 3)
        XCTAssertFalse(offer.evaluate(changeCount: { 3 }, hasStrings: { XCTFail("asked"); return true },
                                      allowed: true, now: 0))
    }

    func testItHidesAfterSixUntouchedSecondsAndATouchRestartsTheTime() {
        var offer = NativeStreamPasteOffer()
        _ = offer.evaluate(changeCount: { 1 }, hasStrings: { true }, allowed: true, now: 10)
        XCTAssertFalse(offer.expire(now: 15.9))
        offer.noteInteraction(now: 15)
        XCTAssertFalse(offer.expire(now: 20.9))
        XCTAssertTrue(offer.expire(now: 21))
        XCTAssertFalse(offer.isVisible)
        XCTAssertFalse(offer.expire(now: 30), "already hidden")
    }

    func testPastingAnotherWayEndsTheOffer() {
        var offer = NativeStreamPasteOffer()
        _ = offer.evaluate(changeCount: { 1 }, hasStrings: { true }, allowed: true, now: 0)
        offer.notePasted(changeCount: 2)
        XCTAssertFalse(offer.isVisible)
        XCTAssertFalse(offer.evaluate(changeCount: { 2 }, hasStrings: { true }, allowed: true, now: 1))
    }

    // MARK: Model

    func testTheModelDecidesFromTheChangeCountAndHasStringsAlone() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let (model, _, _) = makeModel(pasteboard: pasteboard)
        model.refresh()
        XCTAssertFalse(model.isVisible, "not allowed yet")
        XCTAssertEqual(pasteboard.reads, [], "nothing asked while not allowed")

        model.setAllowed(true)
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(pasteboard.reads, ["changeCount", "hasStrings"])

        model.refresh()
        XCTAssertEqual(pasteboard.reads, ["changeCount", "hasStrings", "changeCount"],
                       "the same change is not asked about again")
    }

    func testTheModelHidesOnTimeoutFromAnInjectedClock() {
        let (model, clock, scheduler) = makeModel(pasteboard: FakePasteboard(changeCount: 1, hasStrings: true))
        clock.now = 100
        model.setAllowed(true)
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(scheduler.pending.map(\.delay), [6])

        clock.now = 104
        model.noteInteraction()
        XCTAssertEqual(scheduler.pending.map(\.delay), [6], "rescheduled, the old one cancelled")
        clock.now = 109
        scheduler.fireAll()
        XCTAssertTrue(model.isVisible, "five seconds since the touch")
        XCTAssertEqual(scheduler.pending.map(\.delay), [1])
        clock.now = 110
        scheduler.fireAll()
        XCTAssertFalse(model.isVisible)
        XCTAssertTrue(scheduler.pending.isEmpty)
    }

    func testWithoutAutoHideItStaysUntilUsed() {
        let (model, _, scheduler) = makeModel(pasteboard: FakePasteboard(changeCount: 1, hasStrings: true),
                                              autoHides: false)
        model.setAllowed(true)
        XCTAssertTrue(model.isVisible)
        XCTAssertTrue(scheduler.pending.isEmpty)
        model.dismiss()
        XCTAssertFalse(model.isVisible)
    }

    func testTheModelHidesWhenNoLongerAllowedAndAfterAPaste() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let (model, _, scheduler) = makeModel(pasteboard: pasteboard)
        model.setAllowed(true)
        model.setAllowed(false)
        XCTAssertFalse(model.isVisible, "the drawer opened")
        XCTAssertTrue(scheduler.pending.isEmpty)
        model.setAllowed(true)
        XCTAssertFalse(model.isVisible, "the drawer closed: that copy was offered already")

        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertTrue(model.isVisible)
        model.pasted()
        XCTAssertFalse(model.isVisible)
        model.refresh()
        XCTAssertFalse(model.isVisible)
    }

    func testACopyMadeWhileTheDrawerIsOpenIsOfferedWhenItCloses() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let (model, _, _) = makeModel(pasteboard: pasteboard)
        model.setAllowed(false)
        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertFalse(model.isVisible)
        model.setAllowed(true)
        XCTAssertTrue(model.isVisible)
    }

    func testPastingAnotherWayMeansThatCopyIsNotOffered() {
        let pasteboard = FakePasteboard(changeCount: 5, hasStrings: true)
        let (model, _, _) = makeModel(pasteboard: pasteboard)
        model.clipboardPasted()
        model.setAllowed(true)
        XCTAssertFalse(model.isVisible)
    }

    func testTheLastOfferedChangeIsRememberedAcrossStreams() throws {
        let suite = "StreamPastePillTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pasteboard = FakePasteboard(changeCount: 12, hasStrings: true)

        let (first, _, _) = makeModel(pasteboard: pasteboard, defaults: defaults)
        first.setAllowed(true)
        XCTAssertTrue(first.isVisible)
        XCTAssertEqual(defaults.object(forKey: NativeStreamPastePillModel.handledChangeCountKey) as? Int, 12)

        let (second, _, _) = makeModel(pasteboard: pasteboard, defaults: defaults)
        second.setAllowed(true)
        XCTAssertFalse(second.isVisible, "the clipboard has not changed since it was offered")

        pasteboard.changeCount = 13
        let (third, _, _) = makeModel(pasteboard: pasteboard, defaults: defaults)
        third.setAllowed(true)
        XCTAssertTrue(third.isVisible, "it changed since")
    }

    func testCopiesAndReturnsToTheAppLookAgain() {
        let center = NotificationCenter()
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: false)
        let (model, _, _) = makeModel(pasteboard: pasteboard, notificationCenter: center)
        model.setAllowed(true)
        XCTAssertFalse(model.isVisible)

        pasteboard.changeCount = 2
        pasteboard.hasStrings = true
        center.post(name: UIPasteboard.changedNotification, object: nil)
        XCTAssertTrue(model.isVisible)
        model.dismiss()

        pasteboard.changeCount = 3
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(model.isVisible)
    }

    /// A copy made beside the stream in Split View or Stage Manager, or one from a Mac through
    /// Universal Clipboard, sends no notification while OpenNOW stays active; the model looks at
    /// the change count once a second, and never at what was copied.
    func testWhileAllowedItLooksAtTheChangeCountEverySecondAndNeverAtTheText() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let ticker = ManualTicker()
        let (model, _, _) = makeModel(pasteboard: pasteboard, ticker: ticker)
        XCTAssertFalse(ticker.running, "not allowed yet")

        model.setAllowed(true)
        XCTAssertEqual(ticker.intervals, [1])
        XCTAssertEqual(NativeStreamPastePillModel.pollInterval, 1)
        model.dismiss()
        pasteboard.resetReads()

        ticker.fire()
        XCTAssertEqual(pasteboard.reads, ["changeCount"], "no new copy: only the count is asked")
        XCTAssertFalse(model.isVisible)

        pasteboard.changeCount = 2
        ticker.fire()
        XCTAssertTrue(model.isVisible, "a copy no notification reported")
        XCTAssertEqual(pasteboard.reads, ["changeCount", "changeCount", "hasStrings"])
        XCTAssertTrue(Set(pasteboard.reads).isSubset(of: ["changeCount", "hasStrings"]))

        model.setAllowed(true)
        XCTAssertEqual(ticker.intervals, [1], "one timer however often it is allowed")
    }

    func testTheTimerStopsWhenNotAllowedAndWithTheModel() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let ticker = ManualTicker()
        var model: NativeStreamPastePillModel? = makeModel(pasteboard: pasteboard, ticker: ticker).0
        model?.setAllowed(true)
        XCTAssertTrue(ticker.running)

        model?.setAllowed(false)
        XCTAssertFalse(ticker.running, "the drawer opened, or the stream stopped")
        pasteboard.resetReads()
        pasteboard.changeCount = 2
        ticker.fireStopped()
        XCTAssertEqual(pasteboard.reads, [], "a stopped timer asks nothing")
        XCTAssertEqual(model?.isVisible, false)

        model?.setAllowed(true)
        XCTAssertTrue(ticker.running)
        XCTAssertEqual(ticker.intervals, [1, 1])
        model = nil
        XCTAssertFalse(ticker.running, "the model went away")
    }

    func testTheWindowBecomingKeyLooksAgain() {
        let center = NotificationCenter()
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let (model, _, _) = makeModel(pasteboard: pasteboard, notificationCenter: center)
        model.setAllowed(true)
        model.dismiss()
        pasteboard.changeCount = 2
        center.post(name: UIWindow.didBecomeKeyNotification, object: nil)
        XCTAssertTrue(model.isVisible)
    }

    func testShowsAreCountedOncePerOffer() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let (model, _, _) = makeModel(pasteboard: pasteboard)
        var shows = 0
        model.onShown = { shows += 1 }
        model.setAllowed(true)
        model.refresh()
        model.setAllowed(false)
        model.setAllowed(true)
        XCTAssertEqual(shows, 1)
        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertEqual(shows, 2)
    }

    func testTheSystemPasteboardAnswersWithoutItsText() {
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let probe: NativeStreamPasteboardProbe = pasteboard
        let before = probe.changeCount
        XCTAssertFalse(probe.hasStrings)
        pasteboard.string = "hello"
        XCTAssertNotEqual(probe.changeCount, before)
        XCTAssertTrue(probe.hasStrings)
    }

    // MARK: Paste path and session report

    @MainActor
    func testThePillsPasteIsTypedAsAPasteAndCounted() {
        let coordinator = makeCoordinator()
        defer { coordinator.stop() }
        _ = coordinator.inputBridge.drainKeyboardDiagnostics()
        coordinator.pastePill.onShown?()
        XCTAssertEqual(coordinator.pasteTextIntoStream(String(repeating: "a", count: 2_500), source: .pastePill), 2_000,
                       "the same 2,000-character cap as every paste")
        XCTAssertEqual(coordinator.pasteTextIntoStream("", source: .pastePill), 0)

        let report = coordinator.inputBridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.pastePillShown, 1)
        XCTAssertEqual(report.pasteFromPastePill, 2)
        XCTAssertEqual(report.pasteCharactersQueued, 2_000)
        XCTAssertEqual(report.pasteFromDrawerChip, 0)
    }

    func testTheReportAddsUpPillShowsAndPastes() throws {
        var first = SessionKeyboardDiagnostics()
        first.pastePillShown = 2
        first.notePasteTrigger(.pastePill)
        var second = SessionKeyboardDiagnostics()
        second.pastePillShown = 1
        second.notePasteTrigger(.pastePill)
        second.notePasteTrigger(.pastePill)
        first.add(second)
        XCTAssertEqual(first.pastePillShown, 3)
        XCTAssertEqual(first.pasteFromPastePill, 3)

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
        XCTAssertEqual(object["pastePillShown"] as? Int, 3)
        XCTAssertEqual(object["pasteFromPastePill"] as? Int, 3)
    }

    // MARK: Helpers

    private final class FakePasteboard: NativeStreamPasteboardProbe {
        private var storedChangeCount: Int
        private var storedHasStrings: Bool
        private(set) var reads: [String] = []

        init(changeCount: Int, hasStrings: Bool) {
            storedChangeCount = changeCount
            storedHasStrings = hasStrings
        }

        var changeCount: Int {
            get { reads.append("changeCount"); return storedChangeCount }
            set { storedChangeCount = newValue }
        }

        var hasStrings: Bool {
            get { reads.append("hasStrings"); return storedHasStrings }
            set { storedHasStrings = newValue }
        }

        func resetReads() { reads.removeAll() }
    }

    /// A repeating timer that ticks only when a test fires it.
    private final class ManualTicker {
        private(set) var intervals: [TimeInterval] = []
        private var tick: (() -> Void)?
        private var lastTick: (() -> Void)?
        var running: Bool { tick != nil }

        func start(_ interval: TimeInterval, _ tick: @escaping () -> Void) -> () -> Void {
            intervals.append(interval)
            self.tick = tick
            lastTick = tick
            return { [weak self] in self?.tick = nil }
        }

        func fire() { tick?() }

        /// Runs the last tick even though it was stopped, as a timer firing late would.
        func fireStopped() { lastTick?() }
    }

    private final class ManualClock {
        var now: TimeInterval = 0
    }

    private final class ManualScheduler {
        struct Item {
            let delay: TimeInterval
            let action: () -> Void
            let id: Int
        }

        private(set) var pending: [Item] = []
        private var nextID = 0

        func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) -> () -> Void {
            nextID += 1
            let id = nextID
            pending.append(Item(delay: delay, action: action, id: id))
            return { [weak self] in self?.pending.removeAll { $0.id == id } }
        }

        func fireAll() {
            let items = pending
            pending.removeAll()
            items.forEach { $0.action() }
        }
    }

    private func makeModel(
        pasteboard: FakePasteboard,
        defaults: UserDefaults? = nil,
        autoHides: Bool = true,
        notificationCenter: NotificationCenter? = nil,
        ticker: ManualTicker = ManualTicker()
    ) -> (NativeStreamPastePillModel, ManualClock, ManualScheduler) {
        let clock = ManualClock()
        let scheduler = ManualScheduler()
        let model = NativeStreamPastePillModel(
            pasteboard: pasteboard, defaults: defaults, now: { clock.now },
            schedule: scheduler.schedule, poll: ticker.start, autoHides: { autoHides },
            notificationCenter: notificationCenter)
        return (model, clock, scheduler)
    }

    @MainActor
    private func makeCoordinator() -> NativeStreamCoordinator {
        let session = ActiveSession(
            id: "paste-pill", game: OpenNOWStore.debugStorePreviewGames[0], startedAt: Date(), status: 3,
            queuePosition: nil, seatSetupStep: nil, serverIp: nil, mediaIp: nil, mediaPort: 0,
            signalingServer: nil, signalingUrl: nil, iceServers: [], zone: "EU Central",
            streamingBaseUrl: "https://example.invalid", clientId: "test", deviceId: "test", adState: nil
        )
        return NativeStreamCoordinator(
            session: session, settings: .default, membershipTier: "ULTIMATE", sessionHistory: nil,
            onTouchLayoutChange: { _, _ in }, onStreamerPreferencesChange: { _ in },
            onStreamSharpeningChange: { _, _ in }, onFingerMouseEnabledChange: { _ in },
            onPhoneRumbleFallbackChange: { _ in }, onStreamTutorialCompleted: {},
            onControllerTouchPromptDismissed: {}, onStatsOverlayChange: { _ in },
            onTransportStable: {}, onSelectedVideoProfileRetry: { _ in }, onRuntimeSample: { _ in },
            onSettingsChange: { _ in }, onBuildBugReportDeck: { BugReportPreflightDeck() },
            onSubmitBugReport: { _, _ in .failure(BugReportError.invalid("Test")) }, onClose: {}, onRetry: nil)
    }
}
