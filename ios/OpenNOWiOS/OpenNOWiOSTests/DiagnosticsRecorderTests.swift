import CryptoKit
import XCTest
@testable import OpenNOWiOS

final class DiagnosticsRecorderTests: XCTestCase {
    private let limit = 24_000
    private let json = ["Content-Type": "application/json"]

    // MARK: Redaction gives the same text as the reference

    func testSanitizeMatchesReferenceForGeneratedText() {
        var random = SeededRandom(seed: 1)
        for _ in 0..<4_000 {
            let text = (0..<Int.random(in: 0...6, using: &random))
                .map { _ in Self.fragment(using: &random) }
                .joined(separator: ["", " ", ",", "\n", "'", "\"", ":"].randomElement(using: &random)!)
            XCTAssertEqual(DiagnosticsSanitizer.sanitize(text), ReferenceSanitizer.sanitize(text), text)
        }
    }

    func testEscapedPathsAndAddressesMatchReferenceAndStayRedacted() throws {
        let user = "[REDACTED_USER]", ip = DiagnosticsSanitizer.fingerprint("192.0.2.17", label: "IP")
        var expected = [
            "/Users/": "/Users/", "/Users/ann": "/Users/\(user)", "/Users/\(user)/a": "/Users/\(user)/a",
            #"/Users\/"#: #"/Users\/"#, #"\/Users\/ann""#: #"\/Users\/\#(user)""#, "192.0.2.17": ip
        ]
        // Each level is one more JSON string inside a JSON string.
        for escape in ["", #"\"#, #"\\\"#, #"\\\\\\\"#] {
            let slash = escape + "/"
            expected["\(slash)Users\(slash)ann\(slash)x"] = "\(slash)Users\(slash)\(user)\(slash)x"
            expected["\(slash)Users\(slash)\(user)\(slash)x"] = "\(slash)Users\(slash)\(user)\(slash)x"
            expected["https:\(slash)\(slash)192.0.2.17\(slash)"] = "https:\(slash)\(slash)\(ip)\(slash)"
        }
        for (text, redacted) in expected {
            XCTAssertEqual(DiagnosticsSanitizer.sanitize(text), redacted)
            XCTAssertEqual(ReferenceSanitizer.sanitize(text), redacted)
            XCTAssertEqual(DiagnosticsSanitizer.sanitize(redacted), redacted)

            // The same text as a value, as a key, as JSON inside JSON, and in a body cut off in transfer.
            let inner = String(decoding: try JSONSerialization.data(withJSONObject: [text: [text]]), as: UTF8.self)
            let data = try JSONSerialization.data(withJSONObject: ["inner": inner, text: text])
            assertMatchesReference(data, headers: json)
            assertMatchesReference(data.dropLast(), headers: json)
        }
    }

    func testBodiesMatchReferenceForGeneratedJSON() throws {
        var random = SeededRandom(seed: 2)
        var cut = 0
        for round in 0..<70 {
            // Small bodies fit whole; the large ones are cut at 24,000 characters.
            let items = round.isMultiple(of: 2) ? Int.random(in: 0...4, using: &random) : 900
            let root: Any = round.isMultiple(of: 3)
                ? (0..<items).map { _ in Self.value(depth: 4, using: &random) }
                : Dictionary((0..<items).map { ("\(Self.key(using: &random))\($0)", Self.value(depth: 4, using: &random)) }) { $1 }
            let data = try JSONSerialization.data(withJSONObject: root)
            if assertMatchesReference(data, headers: json) { cut += 1 }
        }
        XCTAssertGreaterThan(cut, 20, "The generated bodies must also cover the cut")
    }

    func testBodiesThatShrinkWhenRedactedStillFillTheLimit() throws {
        // Redaction removes nearly all of these values, both per value and in the finished text.
        let items = (0..<900).map { index -> [String: Any] in
            ["note": "password=" + String(repeating: "x", count: 300) + "\(index)",
             "my-password": "\"" + String(repeating: "y", count: 300),
             String(repeating: "k", count: 300) + "\(index)": 1]
        }
        XCTAssertTrue(assertMatchesReference(try JSONSerialization.data(withJSONObject: items), headers: json))
    }

    /// The one accepted difference from the reference. After text such as `secret:` or `password='`, the
    /// key rule matches up to the next quote, which can be past the cut. The reference then hides all
    /// that is in between; a cut body shows it, redacted like any other text.
    func testAQuotePastTheCutShowsOnlyRedactedText() throws {
        let raw = ["plantedmail@example.com", "Bearer PlantedBearer.abc", "/Users/planteduser/Library",
                   "eyJPlantedHead.UGxhbnRlZA.c2lnbmF0dXJl", "203.0.113.42", "https://203.0.113.77/x",
                   "0a1b2c3d-1111-2222-3333-444455556666", "PlantedOpaque_" + String(repeating: "aB3_", count: 12)]
        let markers = ["plantedmail", "PlantedBearer", "planteduser", "PlantedHead", "203.0.113", "444455556666", "PlantedOpaque",
                       "PlantedSensitive", "PlantedIdentifier", "PlantedPersonal"]
        let planted: [String: Any] = [
            "title": "Shadow Empire", "texts": raw.map { "see \($0) end" }, "exact": raw, "all": raw.joined(separator: " and "),
            "password": "PlantedSensitive one", "accessToken": ["PlantedSensitive"], "deviceId": "PlantedIdentifier",
            "sessionId": ["x": "PlantedIdentifier"], "email": "PlantedPersonal", "userName": ["PlantedPersonal"]
        ]
        let many = Array(repeating: planted, count: 200)

        // Up to the next `"` there can only be numbers, booleans and nulls.
        let literals = (0..<3_000).flatMap { [$0, true, NSNull()] as [Any] }
        for (word, label) in [("secret", "[REDACTED]"), ("device_id", "[REDACTED_ID]"), ("email", "[REDACTED_PII]")] {
            let bodies: [[String: Any]] = [
                ["a": planted, "b \(word):": literals, "c": many],
                ["a": planted, "b": ["my \(word):", literals, many] as [Any]]
            ]
            for body in bodies {
                let (kept, reference) = try keptText(of: body)
                XCTAssertTrue(kept.contains("\(word):\(label)"))
                XCTAssertTrue(kept.contains(" 100,\n"))
                XCTAssertFalse(reference.contains(" 100,\n"))
                for marker in markers { XCTAssertFalse(kept.contains(marker), "\(word) \(marker)") }
            }

            // Up to the next `'` there can also be strings.
            let (kept, reference) = try keptText(of: ["a": planted, "b \(word)='": many, "c": "it's", "d": planted])
            XCTAssertTrue(kept.contains("\(word)=\(label)"))
            XCTAssertGreaterThan(kept.components(separatedBy: "Shadow Empire").count, 10)
            XCTAssertEqual(reference.components(separatedBy: "Shadow Empire").count - 1, 2, "Only `a` and `d`")
            for marker in markers { XCTAssertFalse(kept.contains(marker), "\(word) \(marker)") }
        }
    }

    private func keptText(of body: [String: Any]) throws -> (kept: String, reference: String) {
        let data = try JSONSerialization.data(withJSONObject: body)
        let result = DiagnosticsSanitizer.redactedBody(data, headers: json, keepingFirst: limit)
        XCTAssertFalse(result.isComplete)
        return (String(result.text.prefix(limit)), String(ReferenceSanitizer.redactedBody(data, headers: json).prefix(limit)))
    }

    func testDeepJSONMatchesReference() throws {
        var value: Any = (0..<4_000).map { "item \($0)" }
        for level in 0..<120 { value = level.isMultiple(of: 2) ? ["level\(level)": value, "z": level] : [value, level] }
        XCTAssertTrue(assertMatchesReference(try JSONSerialization.data(withJSONObject: value), headers: json))
    }

    func testOtherBodiesMatchReference() {
        let long = String(repeating: "word person@example.com /Users/person/x ", count: 1_200)
        let bodies: [(Data, [String: String])] = [
            (Data(), json),
            (Data("{\"access_token\":\"abc\", broken ".utf8) + Data(long.utf8), json),
            (Data([0x7B, 0xFF, 0xFE, 0x00]), json),
            (Data([0xFF, 0xD8, 0xFF, 0xE0]), ["Content-Type": "image/jpeg"]),
            (Data("access_token=abc&deviceId=d1&note=a%40example.com&x&code=9&email=p%40example.com".utf8),
             ["content-type": "application/x-www-form-urlencoded; charset=utf-8"]),
            (Data(long.utf8), ["Content-Type": "text/plain"]),
            (Data("[1,2,{\"password\":[1,2]}]".utf8), [:]),
            (Data("\"just a string\"".utf8), json)
        ]
        for (data, headers) in bodies { assertMatchesReference(data, headers: headers) }
    }

    func testSecretsAcrossTheLimitNeverLeak() throws {
        let secrets = Self.secrets
        // Move every kind of secret over the cut, a few characters at a time.
        for padding in stride(from: limit - 420, through: limit + 20, by: 5) {
            for (index, secret) in secrets.enumerated() {
                let object: [String: Any] = [
                    "a": String(repeating: "word ", count: padding / 5),
                    "b": "see \(secret.text) end",
                    "c": (0..<1_500).map { "\($0) \(secret.text)" }
                ]
                // One padding step per secret keeps the run short but still covers each of them.
                guard (padding / 5) % secrets.count == index else { continue }
                let data = try JSONSerialization.data(withJSONObject: object)
                let kept = String(DiagnosticsSanitizer.redactedBody(data, headers: json, keepingFirst: limit).text.prefix(limit))
                XCTAssertFalse(kept.contains(secret.marker), secret.text)
                XCTAssertEqual(kept, String(ReferenceSanitizer.redactedBody(data, headers: json).prefix(limit)))
            }
        }
    }

    // MARK: The store

    func testPlantedSecretsNeverReachTheExport() async throws {
        // A store per group, so that nothing is evicted before it is checked.
        for secret in Self.secrets {
            let store = DiagnosticsHTTPTraceStore()
            for size in [1, 3_000] {
                let items = (0..<size).map { ["n": $0, "t": "x \(secret.text) y"] as [String: Any] }
                let body = try JSONSerialization.data(withJSONObject: ["text": secret.text, "items": items] as [String: Any])
                record(in: store, path: "json", requestBody: body, responseBody: body,
                       query: secret.text.contains { " \\".contains($0) } ? "" : "?q=,\(secret.text)", headers: ["X-Note": secret.text])
            }
            record(in: store, path: "text", responseBody: Data("oops \(secret.text) {".utf8), type: "text/html")
            store.record(source: "test", request: URLRequest(url: URL(string: "https://example.invalid/")!), response: nil, responseData: nil,
                         duration: 0, error: NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "No: \(secret.text)"]))
            let export = await store.export()
            XCTAssertTrue(export.hasPrefix("entries=4 "))
            XCTAssertGreaterThan(export.count, 48_000)
            XCTAssertFalse(export.contains(secret.marker), secret.text)
        }

        let store = DiagnosticsHTTPTraceStore()
        for key in ["access_token", "accessToken", "Access-Token", "ACCESS_TOKEN", "refresh token", "id_token", "clientToken",
                    "auth_key", "code", "codeVerifier", "state", "Set-Cookie", "passwd", "secret", "deviceHashId", "x-device-id",
                    "sub", "subSessionId", "user_id", "e-mail", "userName", "preferred_username", "firstName"] {
            let values: [Any] = ["PLANTED secret", ["PLANTED"], ["x": "PLANTED"]]
            let body = try JSONSerialization.data(withJSONObject: ["list": values.map { [key: $0] }])
            record(in: store, path: "key", requestBody: body, responseBody: body)
        }
        record(in: store, path: "form", requestBody: Data("refresh_token=PLANTED&device_id=PLANTED&note=PLANTED%40example.com".utf8),
               responseBody: nil, headers: ["Content-Type": "application/x-www-form-urlencoded", "Authorization": "GFNJWT PLANTED", "Cookie": "PLANTED"])
        let export = await store.export()
        XCTAssertTrue(export.hasPrefix("entries=24 "))
        XCTAssertFalse(export.contains("PLANTED"))
    }

    func testExportRightAfterRecordingHasEveryEntryInOrder() async {
        let store = DiagnosticsHTTPTraceStore()
        for index in 0..<150 { record(in: store, path: "item\(index)", responseBody: Data("{\"index\":\(index)}".utf8)) }
        let entries = await store.recentEntries()
        XCTAssertEqual(entries.map(\.shortPath), (0..<150).reversed().map { "item\($0)" })
        let export = await store.export()
        XCTAssertTrue(export.hasPrefix("entries=150 maxEntries=180 maxStoredBytes=700000\n"))
        let positions = (0..<150).compactMap { export.range(of: "example.invalid/item\($0)\n")?.lowerBound }
        XCTAssertEqual(positions.count, 150)
        XCTAssertEqual(positions, positions.sorted())
    }

    func testFallingBehindDropsTheOldestBodiesAndSaysSo() async {
        let worker = DispatchQueue(label: "test.trace")
        let store = DiagnosticsHTTPTraceStore(maximumPendingBodyBytes: 10_000, worker: worker)
        worker.suspend()
        for index in 0..<5 {
            record(in: store, path: "item\(index)", responseBody: Data("{\"text\":\"\(String(repeating: "body ", count: 800))\"}".utf8))
        }
        record(in: store, path: "huge", responseBody: Data(repeating: 65, count: 10_001))
        record(in: store, path: "last", responseBody: Data("{\"text\":\"short\"}".utf8))
        worker.resume()

        let entries = await store.recentEntries()
        XCTAssertEqual(entries.map(\.shortPath), ["last", "huge", "item4", "item3", "item2", "item1", "item0"])
        XCTAssertTrue(entries[0].rendered.contains("short"))
        // The oversized one never fits, and everything older than it gave way first.
        XCTAssertTrue(entries[1].rendered.contains("<omitted 10001 bytes: too many responses waiting>"))
        XCTAssertTrue(entries[2...].allSatisfy { $0.rendered.contains("<omitted 4011 bytes") && !$0.rendered.contains("body body") })
        XCTAssertTrue(entries.allSatisfy { $0.statusCode == 200 && !$0.failed })
    }

    func testAWaitingBacklogKeepsTheNewestEntries() async {
        let worker = DispatchQueue(label: "test.trace")
        let store = DiagnosticsHTTPTraceStore(worker: worker)
        worker.suspend()
        for index in 0..<400 { record(in: store, path: "item\(index)", responseBody: Data("{}".utf8)) }
        worker.resume()
        let entries = await store.recentEntries()
        XCTAssertEqual(entries.map(\.shortPath), (220..<400).reversed().map { "item\($0)" })
    }

    // MARK: The recorder

    func testResponsesDoNotWaitForRedaction() async throws {
        let worker = DispatchQueue(label: "test.trace")
        let store = DiagnosticsHTTPTraceStore(worker: worker)
        worker.suspend()
        // Would never return if it waited for the suspended worker.
        let (data, _) = try await fetch("large", store: store)
        XCTAssertEqual(data, StubProtocol.large)
        worker.resume()
        let entries = await store.recentEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[0].rendered.contains("[TRUNCATED bodyChars>24000]"))
    }

    func testManyLargeResponsesAtOnceAreAllRecorded() async throws {
        let store = DiagnosticsHTTPTraceStore()
        try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<30 { group.addTask { try await self.fetch("large?n=\(index)", store: store).0.count } }
            for try await count in group { XCTAssertEqual(count, StubProtocol.large.count) }
        }
        // 700,000 stored bytes hold fewer entries than that, as before.
        let entries = await store.recentEntries()
        XCTAssertGreaterThan(entries.count, 20)
        XCTAssertEqual(entries.map(\.date), entries.map(\.date).sorted(by: >))
        XCTAssertTrue(entries.allSatisfy { !$0.failed && !$0.rendered.contains("person@example.com") })
    }

    func testErrorsAndCancelledRequestsAreRecorded() async throws {
        let store = DiagnosticsHTTPTraceStore()
        do {
            _ = try await fetch("fail", store: store)
            XCTFail("Expected the transport error")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }

        let request = Task { try await self.fetch("hang", store: store) }
        try await Task.sleep(nanoseconds: 100_000_000)
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("Expected cancellation")
        } catch {}

        // A reader whose own task is cancelled still gets the log.
        let reader = Task { await store.recentEntries() }
        reader.cancel()
        let entries = await reader.value
        XCTAssertEqual(entries.map(\.shortPath), ["hang", "fail"])
        XCTAssertTrue(entries.allSatisfy { $0.failed && $0.statusCode == -1 && !$0.rendered.contains("transport.error=none") })
    }

    // MARK: Helpers

    /// Returns whether the body was cut before all of it was processed.
    @discardableResult
    private func assertMatchesReference(_ data: Data, headers: [String: String], line: UInt = #line) -> Bool {
        let expected = ReferenceSanitizer.redactedBody(data, headers: headers)
        let actual = DiagnosticsSanitizer.redactedBody(data, headers: headers, keepingFirst: limit)
        if actual.isComplete {
            XCTAssertEqual(actual.text, expected, line: line)
        } else {
            XCTAssertGreaterThan(expected.count, limit, line: line)
            XCTAssertGreaterThan(actual.text.count, limit, line: line)
            XCTAssertEqual(String(actual.text.prefix(limit)), String(expected.prefix(limit)), line: line)
        }
        XCTAssertEqual(DiagnosticsSanitizer.redactedBody(data, headers: headers), expected, line: line)
        return !actual.isComplete
    }

    private func record(
        in store: DiagnosticsHTTPTraceStore, path: String, requestBody: Data? = nil, responseBody: Data?,
        query: String = "", headers: [String: String] = [:], type: String = "application/json"
    ) {
        let url = URL(string: "https://example.invalid/\(path)\(query)") ?? URL(string: "https://example.invalid/\(path)")!
        var request = URLRequest(url: url)
        request.httpBody = requestBody
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers.merging(["Content-Type": type]) { $1 })
        store.record(source: "test", request: request, response: response, responseData: responseBody, duration: 0.01, error: nil)
    }

    private func fetch(_ path: String, store: DiagnosticsHTTPTraceStore) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let request = URLRequest(url: URL(string: "https://example.invalid/\(path)")!)
        return try await DiagnosticsHTTPRecorder.data(for: request, using: session, source: "test", store: store)
    }

    /// `marker` is the part that must never appear.
    private static let secrets: [(text: String, marker: String)] = [
        ("Bearer PlantedBearer.abc", "PlantedBearer"),
        ("eyJPlantedJwtHead.UGxhbnRlZA.c2lnbmF0dXJl", "PlantedJwtHead"),
        ("https://example.invalid/cb?code=PlantedCode&x=1", "PlantedCode"),
        ("https://example.invalid/cb?deviceId=PlantedDevice", "PlantedDevice"),
        ("access_token=PlantedAccess", "PlantedAccess"),
        ("Password: 'Planted Quoted'", "Planted Quoted"),
        ("plantedmail@example.com", "plantedmail"),
        ("/Users/planteduser/Library", "planteduser"),
        ("0a1b2c3d-1111-2222-3333-444455556666", "444455556666"),
        ("203.0.113.42", "203.0.113"),
        ("https://203.0.113.77/x", "203.0.113"),
        (#"\/Users\/plantedescaped\/Library"#, "plantedescaped"),
        (#"https:\/\/203.0.113.78\/x"#, "203.0.113"),
        (#"\\\/Users\\\/plantednested\\\/Library"#, "plantednested"),
        ("2001:db8:0:1:2:3:4:5", "2001:db8"),
        ("fe80::1234", "fe80::"),
        ("PlantedOpaque_" + String(repeating: "aB3_", count: 12), "PlantedOpaque"),
        ("PlantedBase+/" + String(repeating: "Zm9+", count: 12) + "==", "PlantedBase")
    ]

    private static func key(using random: inout SeededRandom) -> String {
        [
            "id", "title", "Title", "items", "Items2", "items10", "x_y", "ünï", "日本", "🎮", "a\"b", "a/b", "", " ", "z\\n",
            "access_token", "accessToken", "Access-Token", "ACCESS TOKEN", "refreshToken", "code", "State", "Set-Cookie",
            "my-password", "password_hint", "deviceId", "X-Device-Id", "session_id", "sub", "email", "e-mail", "userName",
            "person@example.com", "client-version", "ﬁrst_name", "url", "password=", "user_id: 1",
            "/Users/ann/one", "/Users/bob", #"\/Users\/cat"#, "https://192.0.2.17/a", "/Users/[REDACTED_USER]"
        ].randomElement(using: &random)!
    }

    private static func value(depth: Int, using random: inout SeededRandom) -> Any {
        switch Int.random(in: 0..<(depth > 0 ? 10 : 7), using: &random) {
        case 0: return Int.random(in: -5...Int.max, using: &random)
        case 1: return Double.random(in: -1e9...1e9, using: &random)
        case 2: return [true, false, NSNull()].randomElement(using: &random)!
        case 3...6:
            return (0..<Int.random(in: 0...4, using: &random)).map { _ in fragment(using: &random) }
                .joined(separator: [" ", "", ", "].randomElement(using: &random)!)
        case 7: return (0..<Int.random(in: 0...5, using: &random)).map { _ in value(depth: depth - 1, using: &random) }
        default:
            return Dictionary((0..<Int.random(in: 0...6, using: &random)).map { _ in
                (key(using: &random), value(depth: depth - 1, using: &random))
            }) { $1 }
        }
    }

    private static func fragment(using random: inout SeededRandom) -> String {
        if Int.random(in: 0..<3, using: &random) == 0 { return secrets.randomElement(using: &random)!.text }
        return [
            "Shadow Empire", "plain", "", "é", "e\u{301}", "🎮👩‍👩‍👧", "日本語", "\u{202E}", "\u{A0}", "\t", "\r\n", "\"", "\\", "'", "it's",
            "a:b", "::", "::1", "10:31:22.768Z", "2026-07-13", "1.2.3.4", "1.2.3", "client-version: 2.0.0.0", "Chrome/131.0.0.0",
            "build=1.2.3.4", "GFNJWT", "bearer\u{A0}abc", "ſecret=abc", "\"password\": \"a b\"", "'secret'='c d'",
            "authorization : abc;", "first-name=Ann", "display_name:\"Ann B\"", "&state=1", "?token=x#y", "/Users/", "/Users/é b",
            #"\/Users\/"#, #"\/Users\/ann\"#, #"\/Users\/é b"#, #"/Users\\/a\b"#, #"\/Users\/[REDACTED_USER]\/x"#, "/Users/[REDACTED_USER]",
            #"http:\/\/1.2.3.4"#, #"\/\/1.2.3.4\/"#, ":/", "//", "192.0.2.17", #"{"p":"\/Users\/ann\/x","h":"https:\/\/192.0.2.17\/"}"#,
            "-----", String(repeating: "ab", count: 20), String(repeating: "a", count: 31), String(repeating: "f-", count: 25),
            String(repeating: "/", count: 33), "[ID:0123456789ab]", "x@y.zz", "@", "{}", "<a href=\"x\">", "\u{0}", "\u{7F}"
        ].randomElement(using: &random)!
    }
}

private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Answers without a network. `hang` never answers.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let large = try! JSONSerialization.data(withJSONObject: [
        "items": (0..<2_500).map { ["id": $0, "contact": "person@example.com", "text": String(repeating: "word ", count: 30)] as [String: Any] }
    ])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.lastPathComponent != "hang" else { return }
        guard url.lastPathComponent != "fail" else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.large)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The sanitizer as it was before redaction became incremental: it processes whole bodies and
/// compiles every pattern on use. Slow, simple, and the definition of the correct output.
private enum ReferenceSanitizer {
    private static let sensitiveKeys: Set<String> = [
        "authorization", "proxyauthorization", "cookie", "setcookie", "password", "passwd",
        "secret", "accesstoken", "refreshtoken", "idtoken", "clienttoken", "authtoken",
        "authkey", "code", "codeverifier", "state"
    ]
    private static let identifierKeys: Set<String> = [
        "devicehashid", "deviceid", "xdeviceid", "sessionid", "subsessionid", "userid",
        "accountid", "subject", "sub", "nvclientid", "xrequestid", "requestid"
    ]
    private static let personalKeys: Set<String> = [
        "email", "username", "preferredusername", "displayname", "firstname", "lastname"
    ]

    static func sanitize(_ raw: String) -> String {
        let protectedVersions = protectingSemanticVersions(in: raw)
        var value = protectedVersions.value
        value = replacing(
            in: value,
            pattern: #"(?i)\b(Bearer|GFNJWT)\s+[A-Za-z0-9._~+/=-]+"#,
            with: "$1 [REDACTED]"
        )
        value = replacing(
            in: value,
            pattern: #"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b"#,
            with: "[REDACTED_JWT]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)([?&](?:access_token|refresh_token|id_token|client_token|token|auth_key|code|code_verifier|state|password|secret)=)[^&#\s]+"#,
            with: "$1[REDACTED]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)([?&](?:deviceHashId|deviceId|sessionId|subSessionId|userId|accountId|requestId)=)[^&#\s]+"#,
            with: "$1[REDACTED_ID]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)([\"']?\b(?:authorization|proxy[_-]?authorization|cookie|set[_-]?cookie|password|passwd|secret|access[_-]?token|refresh[_-]?token|id[_-]?token|client[_-]?token|auth[_-]?token|auth[_-]?key|code[_-]?verifier)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
            with: "$1[REDACTED]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)([\"']?\b(?:device[_-]?hash[_-]?id|device[_-]?id|x-device-id|session[_-]?id|subsession[_-]?id|user[_-]?id|account[_-]?id|request[_-]?id|x-request-id)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
            with: "$1[REDACTED_ID]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)([\"']?\b(?:email|user[_-]?name|preferred[_-]?username|display[_-]?name|first[_-]?name|last[_-]?name)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
            with: "$1[REDACTED_PII]"
        )
        value = replacing(
            in: value,
            pattern: #"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#,
            with: "[REDACTED_EMAIL]"
        )
        value = replacing(
            in: value,
            pattern: #"(/Users/)[^/\s]+|(/Users\\+/)(?!\[REDACTED_USER\])[^/\s"]*[^/\s"\\]"#,
            with: "$1$2[REDACTED_USER]"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?<![A-Fa-f0-9])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![A-Fa-f0-9])"#,
            label: "ID"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?<=:\\{0,15}/\\{0,15}/)(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![0-9])"#,
            label: "IP"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?<![0-9/])(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![0-9])"#,
            label: "IP"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![0-9a-f:])"#,
            label: "IP"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?![0-9a-f:])"#,
            label: "IP"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{40,}(?![A-Za-z0-9_-])"#,
            label: "OPAQUE"
        )
        value = replacingMatches(
            in: value,
            pattern: #"(?<![A-Za-z0-9+/=])[A-Za-z0-9+/]{32,}={0,2}(?![A-Za-z0-9+/=])"#,
            label: "OPAQUE"
        )
        return protectedVersions.restoring(in: value)
    }

    static func redactedHeaders(_ headers: [String: String]) -> String {
        headers
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { key, value in
                let normalized = normalizedKey(key)
                if sensitiveKeys.contains(normalized) {
                    return "\(key): [REDACTED]"
                }
                if identifierKeys.contains(normalized) {
                    return "\(key): \(fingerprint(value, label: "ID"))"
                }
                return "\(key): \(sanitize(value))"
            }
            .joined(separator: "\n")
    }

    static func redactedBody(_ data: Data?, headers: [String: String]) -> String {
        guard let data, !data.isEmpty else { return "<empty>" }
        let contentType = headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value.lowercased() ?? ""

        if contentType.contains("json") || data.first == 123 || data.first == 91 {
            if let object = try? JSONSerialization.jsonObject(with: data),
               JSONSerialization.isValidJSONObject(object),
               let redacted = try? JSONSerialization.data(
                   withJSONObject: redactJSONObject(object),
                   options: [.prettyPrinted, .sortedKeys]
               ),
               let text = String(data: redacted, encoding: .utf8) {
                return sanitize(text)
            }
        }

        if contentType.contains("application/x-www-form-urlencoded"),
           let raw = String(data: data, encoding: .utf8) {
            var components = URLComponents()
            components.percentEncodedQuery = raw
            if let items = components.queryItems {
                return items.map { item in
                    let normalized = normalizedKey(item.name)
                    let value = item.value ?? ""
                    if sensitiveKeys.contains(normalized) {
                        return "\(item.name)=[REDACTED]"
                    }
                    if identifierKeys.contains(normalized) {
                        return "\(item.name)=\(fingerprint(value, label: "ID"))"
                    }
                    return "\(item.name)=\(sanitize(value))"
                }.joined(separator: "&")
            }
        }

        guard let text = String(data: data, encoding: .utf8) else {
            return "<binary \(data.count) bytes>"
        }
        return sanitize(text)
    }

    static func fingerprint(_ value: String, label: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        let short = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        return "[\(label):\(short)]"
    }

    private static func redactJSONObject(_ value: Any, key: String? = nil) -> Any {
        if let key {
            let normalized = normalizedKey(key)
            if sensitiveKeys.contains(normalized) {
                return "[REDACTED]"
            }
            if identifierKeys.contains(normalized) {
                return fingerprint(String(describing: value), label: "ID")
            }
            if personalKeys.contains(normalized) {
                return "[REDACTED_PII]"
            }
        }

        if let dictionary = value as? [String: Any] {
            var redacted: [String: Any] = [:]
            for (childKey, child) in dictionary {
                redacted[childKey] = redactJSONObject(child, key: childKey)
            }
            return redacted
        }
        if let array = value as? [Any] {
            return array.map { redactJSONObject($0) }
        }
        if let string = value as? String {
            return sanitize(string)
        }
        return value
    }

    private static func normalizedKey(_ key: String) -> String {
        key.lowercased().filter(\.isLetter)
    }

    private static func replacing(in value: String, pattern: String, with replacement: String) -> String {
        value.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    private static func replacingMatches(in value: String, pattern: String, label: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..., in: value)
        let matches = regex.matches(in: value, range: range)
        var result = value
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: result) else { continue }
            result.replaceSubrange(swiftRange, with: fingerprint(String(result[swiftRange]), label: label))
        }
        return result
    }

    private struct ProtectedText {
        var value: String
        var replacements: [String: String]

        func restoring(in sanitized: String) -> String {
            replacements.reduce(sanitized) { result, replacement in
                result.replacingOccurrences(of: replacement.key, with: replacement.value)
            }
        }
    }

    private static func protectingSemanticVersions(in raw: String) -> ProtectedText {
        let patterns = [
            #"(?i)\b[a-z0-9_-]*(?:version|build)\s*[:=]\s*\d+(?:\.\d+){3}\b"#,
            #"(?i)\b(?:Chrome|Safari|GFN-PC|NVIDIACEFClient)/\d+(?:\.\d+){3}\b"#
        ]
        var protected = ProtectedText(value: raw, replacements: [:])
        var nextIndex = 0
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(
                in: protected.value,
                range: NSRange(protected.value.startIndex..., in: protected.value)
            )
            for match in matches.reversed() {
                guard let range = Range(match.range, in: protected.value) else { continue }
                let placeholder = "[SAFE_VERSION_\(nextIndex)]"
                nextIndex += 1
                protected.replacements[placeholder] = String(protected.value[range])
                protected.value.replaceSubrange(range, with: placeholder)
            }
        }
        return protected
    }
}
