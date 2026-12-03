import Foundation
import XCTest
@testable import OpenNOWiOS

/// Text typed into the game one Unicode scalar per packet, a frame apart: the host types only
/// the first character of a packet. Driven by a hand-cranked ticker in place of the run loop.
final class StreamTextTypingTests: XCTestCase {
    // MARK: Encoding

    func testOneCharacterPacketKeepsItsFraming() {
        let batch = NativeStreamInputEncoder().encodeUnicodeText("a")
        XCTAssertEqual(batch.packets.map { [UInt8]($0) }, [[0x22, 0x17, 0, 0, 0, 0x61]])
        XCTAssertEqual(batch.characterCount, 1)
    }

    func testEveryScalarHasAPacketOfItsOwn() {
        let batch = NativeStreamInputEncoder().encodeUnicodeText("hé世🦫")
        XCTAssertEqual(batch.characterCount, 4)
        XCTAssertEqual(batch.characters.map(\.count), [1, 1, 1, 1])
        XCTAssertEqual(payloads(batch), ["h", "é", "世", "🦫"])
        XCTAssertEqual(batch.packets.map { [UInt8]($0).count }, [6, 7, 8, 9])
    }

    /// A character built from several scalars goes as each of them in turn.
    func testMultiScalarCharactersSendEachScalar() {
        let batch = NativeStreamInputEncoder().encodeUnicodeText("👍🏽e\u{301}🇭🇺")
        XCTAssertEqual(batch.characterCount, 3)
        XCTAssertEqual(batch.characters.map(\.count), [2, 2, 2])
        XCTAssertEqual(payloads(batch), ["👍", "🏽", "e", "\u{301}", "🇭", "🇺"])
    }

    /// CR LF is one line break: it goes as its CR, never as two breaks. A lone LF or CR stays.
    func testCarriageReturnLineFeedIsOneLineBreak() {
        let batch = NativeStreamInputEncoder().encodeUnicodeText("a\r\nb\nc\r")
        XCTAssertEqual(batch.characterCount, 6)
        XCTAssertEqual(payloads(batch), ["a", "\r", "b", "\n", "c", "\r"])
    }

    // MARK: Pacing

    func testFirstScalarGoesAtOnceAndTheRestOneFrameApart() {
        let clock = ManualTicker()
        var sent: [String] = []
        var characters = 0
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { sent.append(Self.payload($0)) }
        typist.onCharacterSent = { _ in characters += 1 }

        typist.type(NativeStreamInputEncoder().encodeUnicodeText("ab👍🏽"), paste: true, replacingPending: false)
        XCTAssertEqual(sent, ["a"])
        XCTAssertEqual(clock.intervals, [1.0 / 60])
        XCTAssertEqual(NativeStreamTextTypist.interval, 0.0167, accuracy: 0.0001)

        clock.tick()
        XCTAssertEqual(sent, ["a", "b"])
        clock.tick()
        XCTAssertEqual(sent, ["a", "b", "👍"])
        XCTAssertEqual(characters, 2, "the emoji is not typed until its modifier goes too")
        clock.tick()
        XCTAssertEqual(sent, ["a", "b", "👍", "🏽"])
        XCTAssertEqual(characters, 3)
        XCTAssertFalse(clock.running, "stops once everything has gone")
        XCTAssertEqual(typist.pendingPacketCount, 0)
    }

    func testOneCharacterNeedsNoTicker() {
        let clock = ManualTicker()
        var sent = 0
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { _ in sent += 1 }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("x"), paste: false, replacingPending: false)
        XCTAssertEqual(sent, 1)
        XCTAssertTrue(clock.intervals.isEmpty)
    }

    /// The real ticker: every scalar arrives, in order, from the main run loop.
    func testMainRunLoopTypesEveryScalarInOrder() {
        var sent: [String] = []
        let done = expectation(description: "typed")
        let typist = NativeStreamTextTypist { packet in
            XCTAssertTrue(Thread.isMainThread)
            sent.append(Self.payload(packet))
            if sent.count == 5 { done.fulfill() }
        }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("ab👍🏽\r\n"), paste: true, replacingPending: false)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(sent, ["a", "b", "👍", "🏽", "\r"])
        XCTAssertEqual(typist.pendingPacketCount, 0)
    }

    // MARK: Cancelling

    func testNewPasteReplacesThePendingOneAtTheSamePace() {
        let clock = ManualTicker()
        var sent: [String] = []
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { sent.append(Self.payload($0)) }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("abc"), paste: true, replacingPending: true)
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("xy"), paste: true, replacingPending: true)
        XCTAssertEqual(sent, ["a"], "the replacement waits for the next frame")
        clock.tick()
        clock.tick()
        XCTAssertEqual(sent, ["a", "x", "y"])
        XCTAssertFalse(clock.running)
    }

    /// Stream-keyboard text has already left the keyboard's field, so a paste never drops it.
    func testNewPasteReplacesOnlyThePendingPaste() {
        let clock = ManualTicker()
        var sent: [String] = []
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { sent.append(Self.payload($0)) }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("abc"), paste: false, replacingPending: false)
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("123"), paste: true, replacingPending: true)
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("de"), paste: false, replacingPending: false)
        clock.tick()
        clock.tick()
        clock.tick()
        XCTAssertEqual(sent, ["a", "b", "c", "1"])
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("xy"), paste: true, replacingPending: true)
        while clock.running { clock.tick() }
        XCTAssertEqual(sent, ["a", "b", "c", "1", "d", "e", "x", "y"])
    }

    func testKeyboardTextQueuesBehindTextStillBeingTyped() {
        let clock = ManualTicker()
        var sent: [String] = []
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { sent.append(Self.payload($0)) }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("ab"), paste: false, replacingPending: false)
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("c"), paste: false, replacingPending: false)
        clock.tick()
        clock.tick()
        XCTAssertEqual(sent, ["a", "b", "c"])
        XCTAssertEqual(clock.intervals.count, 1, "one ticker for both")
    }

    func testCancelDropsWhatIsLeft() {
        let clock = ManualTicker()
        var sent: [String] = []
        let typist = NativeStreamTextTypist(ticker: clock.ticker) { sent.append(Self.payload($0)) }
        typist.type(NativeStreamInputEncoder().encodeUnicodeText("abc"), paste: true, replacingPending: true)
        typist.cancel()
        XCTAssertFalse(clock.running)
        clock.tick()
        XCTAssertEqual(sent, ["a"])
        XCTAssertEqual(typist.pendingPacketCount, 0)
    }

    // MARK: Bridge

    func testPasteReturnsCharactersAcceptedAndReportsThoseTyped() {
        let (bridge, sink, clock) = makeBridge()
        XCTAssertEqual(bridge.pasteUnicodeText("hi👍🏽"), 3)
        XCTAssertEqual(sink.texts, ["h"])
        clock.tick()
        var report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.pasteCharactersQueued, 3)
        XCTAssertEqual(report.pasteCharactersSent, 2)
        clock.tick()
        clock.tick()
        XCTAssertEqual(sink.texts, ["h", "i", "👍", "🏽"])
        report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.pasteCharactersQueued, 0)
        XCTAssertEqual(report.pasteCharactersSent, 1)
    }

    func testKeyboardTextIsNotCountedAsPaste() {
        let (bridge, _, clock) = makeBridge()
        XCTAssertEqual(bridge.sendUnicodeText("ok"), 2)
        clock.tick()
        let report = bridge.drainKeyboardDiagnostics()
        XCTAssertEqual(report.pasteCharactersQueued, 0)
        XCTAssertEqual(report.pasteCharactersSent, 0)
    }

    /// Clear selects all and deletes: no text still being typed may land after it.
    func testClearCancelsTextStillBeingTyped() {
        let (bridge, sink, clock) = makeBridge()
        bridge.pasteUnicodeText("abc")
        bridge.clearRemoteText()
        XCTAssertFalse(clock.running)
        clock.tick()
        XCTAssertEqual(sink.events, ["text a", "down 41", "up 41", "down 08", "up 08"])
    }

    func testStoppingInputCancelsTextStillBeingTyped() {
        let (bridge, sink, clock) = makeBridge()
        bridge.pasteUnicodeText("abc")
        bridge.detach()
        XCTAssertFalse(clock.running)
        clock.tick()
        XCTAssertEqual(sink.texts, ["a"])
    }

    // MARK: Session report

    func testKeyboardReportSectionHoldsOnlyCountsAndAnswers() throws {
        var section = SessionKeyboardDiagnostics()
        section.gameControllerKeyEvents = 4
        section.uiKitKeyEvents = 2
        section.uiKitCommandSeen = true
        section.notePasteTrigger(.keyCommand)
        section.notePasteTrigger(.fallback)
        section.commandVWithoutSurfaceFocused = 1
        section.pasteCharactersQueued = 12
        section.pasteCharactersSent = 5

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(section)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), [
            "gameControllerKeyEvents", "uiKitKeyEvents", "gameControllerCommandSeen", "uiKitCommandSeen",
            "gameControllerCommandWithV", "pasteFromSystemPasteAction", "pasteFromKeyCommand",
            "pasteFromFallback", "pasteFromDrawerChip", "pasteFromPastePill", "pastePillShown",
            "commandVWithSurfaceFocused",
            "commandVWithoutSurfaceFocused", "pasteCharactersQueued", "pasteCharactersSent"
        ])
        for (key, value) in object {
            XCTAssertTrue(value is NSNumber, "\(key) is a count or a yes-or-no answer")
        }
        XCTAssertEqual(object["pasteFromKeyCommand"] as? Int, 1)
        XCTAssertEqual(object["uiKitCommandSeen"] as? Bool, true)
    }

    func testSessionReportAddsUpTheKeyboardAcrossSamples() throws {
        let accumulator = StreamSessionReportAccumulator(launchProfile: StreamReportLaunchProfile(
            gameTitle: "Test", selectedProfile: Self.profile, eligibleProfile: Self.profile,
            initialProfile: Self.profile, requestedCodec: "H264", eligibleCodec: "H264", hdrRequested: false))
        var first = SessionKeyboardDiagnostics()
        first.gameControllerKeyEvents = 3
        first.notePasteTrigger(.keyCommand)
        first.pasteCharactersQueued = 10
        first.pasteCharactersSent = 4
        var second = SessionKeyboardDiagnostics()
        second.gameControllerKeyEvents = 2
        second.gameControllerCommandWithV = true
        second.pasteCharactersSent = 6
        accumulator.record(StreamRuntimeSample(timestamp: 0, pingMs: 20, keyboard: first))
        accumulator.record(StreamRuntimeSample(timestamp: 1, pingMs: 20))
        accumulator.record(StreamRuntimeSample(timestamp: 2, pingMs: 20, keyboard: second))

        let report = try XCTUnwrap(accumulator.finish())
        XCTAssertEqual(report.keyboard.gameControllerKeyEvents, 5)
        XCTAssertTrue(report.keyboard.gameControllerCommandWithV)
        XCTAssertEqual(report.keyboard.pasteFromKeyCommand, 1)
        XCTAssertEqual(report.keyboard.pasteCharactersQueued, 10)
        XCTAssertEqual(report.keyboard.pasteCharactersSent, 10)

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertNotNil(object["keyboard"] as? [String: Any])
    }

    // MARK: Helpers

    private static let profile = StreamVideoProfile(width: 1_920, height: 1_080, fps: 60, maxBitrateKbps: 35_000)

    private func payloads(_ batch: NativeStreamUnicodeInputBatch) -> [String] {
        batch.packets.map(Self.payload)
    }

    private static func payload(_ packet: Data) -> String {
        String(decoding: packet.dropFirst(5), as: UTF8.self)
    }

    private func makeBridge() -> (NativeStreamInputBridge, TextEventSink, ManualTicker) {
        let clock = ManualTicker()
        let bridge = NativeStreamInputBridge(textTicker: clock.ticker)
        let sink = TextEventSink()
        bridge.sink = sink
        return (bridge, sink, clock)
    }
}

/// A ticker that ticks only when told to.
private final class ManualTicker {
    private(set) var intervals: [TimeInterval] = []
    private var tickHandler: (() -> Void)?
    var running: Bool { tickHandler != nil }

    var ticker: NativeStreamTextTypist.Ticker {
        { [unowned self] interval, tick in
            intervals.append(interval)
            tickHandler = tick
            return { [weak self] in self?.tickHandler = nil }
        }
    }

    func tick() { tickHandler?() }
}

/// Records text packets as "text <scalar>" and key packets as "down 41" or "up 41".
private final class TextEventSink: NativeStreamInputSink {
    var events: [String] = []
    /// The text packets' scalars on their own: a skin-tone modifier after "text " would join
    /// the space's character.
    private(set) var texts: [String] = []

    func sendReliableInput(_ data: Data) {
        var bytes = [UInt8](data)
        if bytes.first == 0x23, bytes.count > 10, bytes[9] == 0x22 { bytes = Array(bytes[10...]) }
        if bytes.count >= 5, bytes[0] == 0x22, bytes[1] == 23 {
            let text = String(decoding: bytes[5...], as: UTF8.self)
            texts.append(text)
            events.append("text " + text)
            return
        }
        guard bytes.count >= 18, bytes[0] == 3 || bytes[0] == 4 else { return }
        events.append(String(format: "%@ %02x", bytes[0] == 3 ? "down" : "up", UInt16(bytes[4]) << 8 | UInt16(bytes[5])))
    }

    func sendPartiallyReliableInput(_ data: Data) {}
    func logInputEvent(_ message: String) {}
}
