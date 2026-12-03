import Foundation
import UIKit
import XCTest
@testable import OpenNOWiOS

/// The Paste pill beside the stream controls button: which clipboard changes light it up, that
/// it decides without reading what was copied, and what the session report counts.
final class StreamPastePillTests: XCTestCase {
    // MARK: Offer

    func testANewCopyWithTextIsNewUntilItIsPasted() {
        var offer = NativeStreamPasteOffer()
        XCTAssertTrue(offer.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true))
        XCTAssertTrue(offer.hasNewCopy)
        XCTAssertFalse(offer.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true),
                       "found once")
        XCTAssertTrue(offer.hasNewCopy, "still not pasted")

        offer.notePasted(changeCount: 4)
        XCTAssertFalse(offer.hasNewCopy)
        XCTAssertEqual(offer.pastedChangeCount, 4)
        XCTAssertFalse(offer.evaluate(changeCount: { 4 }, hasStrings: { true }, allowed: true))
        XCTAssertTrue(offer.evaluate(changeCount: { 5 }, hasStrings: { true }, allowed: true),
                      "a new copy is new again")
    }

    func testACopyWithoutTextIsNotNewAndReplacesOneThatWas() {
        var offer = NativeStreamPasteOffer()
        XCTAssertFalse(offer.evaluate(changeCount: { 7 }, hasStrings: { false }, allowed: true))
        XCTAssertFalse(offer.hasNewCopy)
        XCTAssertTrue(offer.evaluate(changeCount: { 8 }, hasStrings: { true }, allowed: true))
        XCTAssertFalse(offer.evaluate(changeCount: { 9 }, hasStrings: { false }, allowed: true))
        XCTAssertFalse(offer.hasNewCopy, "an image was copied over the text")
    }

    func testAChangePastedBeforeIsNotNewAtTheNextStreamStart() {
        var offer = NativeStreamPasteOffer(pastedChangeCount: 9)
        XCTAssertFalse(offer.evaluate(changeCount: { 9 }, hasStrings: { XCTFail("asked"); return true },
                                      allowed: true))
        XCTAssertTrue(offer.evaluate(changeCount: { 10 }, hasStrings: { true }, allowed: true))
    }

    func testWhileNotAllowedItAsksTheClipboardNothingAndKeepsItsState() {
        var offer = NativeStreamPasteOffer()
        _ = offer.evaluate(changeCount: { 1 }, hasStrings: { true }, allowed: true)
        XCTAssertFalse(offer.evaluate(changeCount: { XCTFail("change count read"); return 2 },
                                      hasStrings: { XCTFail("hasStrings read"); return true },
                                      allowed: false))
        XCTAssertTrue(offer.hasNewCopy)
    }

    func testHasStringsIsAskedOnceForEachChange() {
        var offer = NativeStreamPasteOffer()
        var asked = 0
        for _ in 0..<3 {
            _ = offer.evaluate(changeCount: { 3 }, hasStrings: { asked += 1; return false }, allowed: true)
        }
        XCTAssertEqual(asked, 1)
    }

    // MARK: Model

    func testTheModelDecidesFromTheChangeCountAndHasStringsAlone() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let model = makeModel(pasteboard: pasteboard)
        model.refresh()
        XCTAssertFalse(model.hasNewCopy, "not allowed yet")
        XCTAssertEqual(pasteboard.reads, [], "nothing asked while not allowed")

        model.setAllowed(true)
        XCTAssertTrue(model.hasNewCopy)
        XCTAssertEqual(pasteboard.reads, ["changeCount", "hasStrings"])

        model.refresh()
        XCTAssertEqual(pasteboard.reads, ["changeCount", "hasStrings", "changeCount"],
                       "the same change is not asked about again")
    }

    func testANewCopyStaysNewWhileNotAllowedAndUntilPasted() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let model = makeModel(pasteboard: pasteboard)
        model.setAllowed(true)
        model.setAllowed(false)
        XCTAssertTrue(model.hasNewCopy, "the drawer opened")
        model.setAllowed(true)
        XCTAssertTrue(model.hasNewCopy)

        model.pasted()
        XCTAssertFalse(model.hasNewCopy)
        model.refresh()
        XCTAssertFalse(model.hasNewCopy)

        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertTrue(model.hasNewCopy)
    }

    func testACopyMadeWhileTheDrawerIsOpenIsNewWhenItCloses() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let model = makeModel(pasteboard: pasteboard)
        model.setAllowed(true)
        model.pasted()
        model.setAllowed(false)
        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertFalse(model.hasNewCopy)
        model.setAllowed(true)
        XCTAssertTrue(model.hasNewCopy)
    }

    func testTheLastPastedChangeIsRememberedAcrossStreams() throws {
        let suite = "StreamPastePillTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pasteboard = FakePasteboard(changeCount: 12, hasStrings: true)

        let first = makeModel(pasteboard: pasteboard, defaults: defaults)
        first.setAllowed(true)
        XCTAssertTrue(first.hasNewCopy)
        XCTAssertNil(defaults.object(forKey: NativeStreamPastePillModel.pastedChangeCountKey))

        let second = makeModel(pasteboard: pasteboard, defaults: defaults)
        second.setAllowed(true)
        XCTAssertTrue(second.hasNewCopy, "seen before, but never pasted")
        second.pasted()
        XCTAssertEqual(defaults.object(forKey: NativeStreamPastePillModel.pastedChangeCountKey) as? Int, 12)

        let third = makeModel(pasteboard: pasteboard, defaults: defaults)
        third.setAllowed(true)
        XCTAssertFalse(third.hasNewCopy, "the clipboard has not changed since it was pasted")

        pasteboard.changeCount = 13
        let fourth = makeModel(pasteboard: pasteboard, defaults: defaults)
        fourth.setAllowed(true)
        XCTAssertTrue(fourth.hasNewCopy, "it changed since")
    }

    func testCopiesAndReturnsToTheAppLookAgain() {
        let center = NotificationCenter()
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: false)
        let model = makeModel(pasteboard: pasteboard, notificationCenter: center)
        model.setAllowed(true)
        XCTAssertFalse(model.hasNewCopy)

        for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification,
                     UIWindow.didBecomeKeyNotification] {
            pasteboard.hasStrings = true
            pasteboard.changeCount += 1
            center.post(name: name, object: nil)
            XCTAssertTrue(model.hasNewCopy, "\(name.rawValue)")
            model.pasted()
        }
    }

    /// A copy made beside the stream in Split View or Stage Manager, or one from a Mac through
    /// Universal Clipboard, sends no notification while OpenNOW stays active; the model looks at
    /// the change count once a second, and never at what was copied.
    func testWhileAllowedItLooksAtTheChangeCountEverySecondAndNeverAtTheText() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let ticker = ManualTicker()
        let model = makeModel(pasteboard: pasteboard, ticker: ticker)
        XCTAssertFalse(ticker.running, "not allowed yet")

        model.setAllowed(true)
        XCTAssertEqual(ticker.intervals, [1])
        XCTAssertEqual(NativeStreamPastePillModel.pollInterval, 1)
        model.pasted()
        pasteboard.resetReads()

        ticker.fire()
        XCTAssertEqual(pasteboard.reads, ["changeCount"], "no new copy: only the count is asked")
        XCTAssertFalse(model.hasNewCopy)

        pasteboard.changeCount = 2
        ticker.fire()
        XCTAssertTrue(model.hasNewCopy, "a copy no notification reported")
        XCTAssertEqual(pasteboard.reads, ["changeCount", "changeCount", "hasStrings"])

        model.setAllowed(true)
        XCTAssertEqual(ticker.intervals, [1], "one timer however often it is allowed")
    }

    func testTheTimerStopsWhenNotAllowedAndWithTheModel() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: false)
        let ticker = ManualTicker()
        var model: NativeStreamPastePillModel? = makeModel(pasteboard: pasteboard, ticker: ticker)
        model?.setAllowed(true)
        XCTAssertTrue(ticker.running)

        model?.setAllowed(false)
        XCTAssertFalse(ticker.running, "immersive mode, the drawer, or the stream stopped")
        pasteboard.resetReads()
        pasteboard.changeCount = 2
        pasteboard.hasStrings = true
        ticker.fireStopped()
        XCTAssertEqual(pasteboard.reads, [], "a stopped timer asks nothing")
        XCTAssertEqual(model?.hasNewCopy, false)

        model?.setAllowed(true)
        XCTAssertTrue(ticker.running)
        XCTAssertEqual(ticker.intervals, [1, 1])
        model = nil
        XCTAssertFalse(ticker.running, "the model went away")
    }

    func testNewCopiesAreCountedOncePerChange() {
        let pasteboard = FakePasteboard(changeCount: 1, hasStrings: true)
        let model = makeModel(pasteboard: pasteboard)
        var found = 0
        model.onNewCopy = { found += 1 }
        model.setAllowed(true)
        model.refresh()
        model.setAllowed(false)
        model.setAllowed(true)
        XCTAssertEqual(found, 1)
        pasteboard.changeCount = 2
        model.refresh()
        XCTAssertEqual(found, 2)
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
        coordinator.pastePill.onNewCopy?()
        XCTAssertEqual(coordinator.pasteTextIntoStream(String(repeating: "a", count: 2_500)), 2_000,
                       "the 2,000-character cap")
        XCTAssertEqual(coordinator.pasteTextIntoStream(""), 0)

        let report = coordinator.inputBridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.pastePillShown, 1)
        XCTAssertEqual(report.pasteFromPastePill, 2)
        XCTAssertEqual(report.pasteCharactersQueued, 2_000)
    }

    func testTheReportAddsUpNewCopiesAndPastes() throws {
        var first = SessionKeyboardDiagnostics()
        first.pastePillShown = 2
        first.pasteFromPastePill = 1
        var second = SessionKeyboardDiagnostics()
        second.pastePillShown = 1
        second.pasteFromPastePill = 2
        first.add(second)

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

    private func makeModel(
        pasteboard: FakePasteboard,
        defaults: UserDefaults? = nil,
        notificationCenter: NotificationCenter? = nil,
        ticker: ManualTicker = ManualTicker()
    ) -> NativeStreamPastePillModel {
        NativeStreamPastePillModel(pasteboard: pasteboard, defaults: defaults, poll: ticker.start,
                                   notificationCenter: notificationCenter)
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
