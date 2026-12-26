import CryptoKit
import Foundation

/// Bounded, process-local history retained after a coordinator stops or retries.
/// No SDP, payloads, credentials, or peer identities are recorded here.
@MainActor
final class StreamConnectionDiagnostics {
    static let shared = StreamConnectionDiagnostics()

    struct Attempt {
        let id: UUID
        let startedAt: Date
        let endpoint: String
        var stage = "connecting"
        var packets = 0
        var invalidPackets = 0
        var offers = 0
        var sends = 0
        var sendFailures = 0
        var lastFailure: String?
        var closeCode: Int?
        var httpStatus: Int?
        var timing: String?
    }

    private let capacity: Int
    private(set) var attempts: [Attempt] = []

    init(capacity: Int = 8) { self.capacity = min(32, max(1, capacity)) }

    @discardableResult
    func begin(endpoint: String, now: Date = .now) -> UUID {
        let id = UUID()
        // URL queries can carry pairing/auth values, so retain only the sanitized host/path.
        var components = URLComponents(string: endpoint)
        components?.query = nil
        components?.user = nil
        components?.password = nil
        components?.fragment = nil
        let safe = DiagnosticsSanitizer.sanitize(String((components?.string ?? "unknown").prefix(400)))
        attempts.append(Attempt(id: id, startedAt: now, endpoint: safe))
        if attempts.count > capacity { attempts.removeFirst(attempts.count - capacity) }
        return id
    }

    func update(_ id: UUID?, _ update: (inout Attempt) -> Void) {
        guard let id, let index = attempts.firstIndex(where: { $0.id == id }) else { return }
        update(&attempts[index])
    }

    func failure(_ id: UUID?, error: Error) {
        let error = error as NSError
        update(id) {
            $0.lastFailure = DiagnosticsSanitizer.sanitize(String(error.domain.prefix(120))) + " code=\(error.code) at=\(DiagnosticsSanitizer.sanitize($0.stage))"
            if !["local_stop", "local_retry"].contains($0.stage) { $0.stage = "failed" }
        }
    }

    func export() -> String {
        let formatter = ISO8601DateFormatter()
        return (["attempts=\(attempts.count) retention=inMemoryOnly sendCompletionIsNotServerAcknowledgment=true"]
            + attempts.enumerated().map { index, value in
                "attempt=\(index + 1) started=\(formatter.string(from: value.startedAt)) endpoint=\(value.endpoint) "
                    + "stage=\(value.stage) packets=\(value.packets) invalid=\(value.invalidPackets) offers=\(value.offers) "
                    + "sends=\(value.sends) sendFailures=\(value.sendFailures) close=\(value.closeCode.map(String.init) ?? "none") "
                    + "http=\(value.httpStatus.map(String.init) ?? "none") failure=\(value.lastFailure ?? "none") timing=\(value.timing ?? "none")"
            }).joined(separator: "\n")
    }
}

enum DiagnosticsSanitizer {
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

    /// What a rule cannot match without. One scan of the text finds these, so the many short values
    /// in a catalog reply (titles, enum names) skip rules that could never touch them. Replacements
    /// only remove these or add a lone `:` inside brackets, so the scan stays valid for every rule.
    private struct Markers: OptionSet {
        let rawValue: Int
        static let space = Markers(rawValue: 1)
        static let dot = Markers(rawValue: 2)
        static let equals = Markers(rawValue: 4)
        static let colon = Markers(rawValue: 8)
        /// `:` or `=`
        static let separator = Markers(rawValue: 16)
        static let at = Markers(rawValue: 32)
        static let slash = Markers(rawValue: 64)
        /// 32 or more characters in a row that can form an identifier or an opaque token.
        static let longRun = Markers(rawValue: 128)

        init(rawValue: Int) { self.rawValue = rawValue }

        init(in text: String) {
            var found: Markers = []
            var run = 0
            for byte in text.utf8 {
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                     UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"),
                     UInt8(ascii: "+"), UInt8(ascii: "/"):
                    if byte == UInt8(ascii: "/") { found.insert(.slash) }
                    run += 1
                    if run == 32 { found.insert(.longRun) }
                    continue
                case UInt8(ascii: "."): found.insert(.dot)
                case UInt8(ascii: "="): found.formUnion([.equals, .separator])
                case UInt8(ascii: ":"): found.formUnion([.colon, .separator])
                case UInt8(ascii: "@"): found.insert(.at)
                // `\s` also matches spaces outside ASCII.
                case 0...32, 128...: found.insert(.space)
                default: break
                }
                run = 0
            }
            self = found
        }
    }

    private struct Rule {
        enum Replacement {
            case template(String)
            case fingerprint(String)
        }

        let regex: NSRegularExpression
        let needs: Markers
        let replacement: Replacement

        init(_ pattern: String, needs: Markers, _ replacement: Replacement) {
            // The patterns are constants. Failing here is better than silently not redacting.
            regex = try! NSRegularExpression(pattern: pattern)
            self.needs = needs
            self.replacement = replacement
        }

        func apply(to value: String) -> String {
            switch replacement {
            case .template(let template):
                return regex.stringByReplacingMatches(
                    in: value,
                    range: NSRange(value.startIndex..., in: value),
                    withTemplate: template
                )
            case .fingerprint(let label):
                return DiagnosticsSanitizer.replacingMatches(in: value, regex: regex, label: label)
            }
        }
    }

    /// Compiled once: compiling them for every value cost more than matching. Order matters.
    private static let rules: [Rule] = [
        Rule(#"(?i)\b(Bearer|GFNJWT)\s+[A-Za-z0-9._~+/=-]+"#,
             needs: [.space], .template("$1 [REDACTED]")),
        Rule(#"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b"#,
             needs: [.dot], .template("[REDACTED_JWT]")),
        Rule(#"(?i)([?&](?:access_token|refresh_token|id_token|client_token|token|auth_key|code|code_verifier|state|password|secret)=)[^&#\s]+"#,
             needs: [.equals], .template("$1[REDACTED]")),
        Rule(#"(?i)([?&](?:deviceHashId|deviceId|sessionId|subSessionId|userId|accountId|requestId)=)[^&#\s]+"#,
             needs: [.equals], .template("$1[REDACTED_ID]")),
        Rule(#"(?i)([\"']?\b(?:authorization|proxy[_-]?authorization|cookie|set[_-]?cookie|password|passwd|secret|access[_-]?token|refresh[_-]?token|id[_-]?token|client[_-]?token|auth[_-]?token|auth[_-]?key|code[_-]?verifier)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
             needs: [.separator], .template("$1[REDACTED]")),
        Rule(#"(?i)([\"']?\b(?:device[_-]?hash[_-]?id|device[_-]?id|x-device-id|session[_-]?id|subsession[_-]?id|user[_-]?id|account[_-]?id|request[_-]?id|x-request-id)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
             needs: [.separator], .template("$1[REDACTED_ID]")),
        Rule(#"(?i)([\"']?\b(?:email|user[_-]?name|preferred[_-]?username|display[_-]?name|first[_-]?name|last[_-]?name)\b[\"']?\s*[:=]\s*)(?:\"[^\"]*\"|'[^']*'|[^\s,;&}]+)"#,
             needs: [.separator], .template("$1[REDACTED_PII]")),
        Rule(#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#,
             needs: [.at], .template("[REDACTED_EMAIL]")),
        // JSON text can escape slashes (`\/Users\/name`), as `JSONSerialization` does.
        Rule(#"(/Users/)[^/\s]+|(/Users\\+/)(?!\[REDACTED_USER\])[^/\s"]*[^/\s"\\]"#,
             needs: [.slash], .template("$1$2[REDACTED_USER]")),
        Rule(#"(?<![A-Fa-f0-9])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![A-Fa-f0-9])"#,
             needs: [.longRun], .fingerprint("ID")),
        Rule(#"(?<=:\\{0,15}/\\{0,15}/)(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![0-9])"#,
             needs: [.dot, .slash], .fingerprint("IP")),
        Rule(#"(?<![0-9/])(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?![0-9])"#,
             needs: [.dot], .fingerprint("IP")),
        Rule(#"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![0-9a-f:])"#,
             needs: [.colon], .fingerprint("IP")),
        Rule(#"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?![0-9a-f:])"#,
             needs: [.colon], .fingerprint("IP")),
        Rule(#"(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{40,}(?![A-Za-z0-9_-])"#,
             needs: [.longRun], .fingerprint("OPAQUE")),
        Rule(#"(?<![A-Za-z0-9+/=])[A-Za-z0-9+/]{32,}={0,2}(?![A-Za-z0-9+/=])"#,
             needs: [.longRun], .fingerprint("OPAQUE"))
    ]

    private static let versionRegexes = [
        #"(?i)\b[a-z0-9_-]*(?:version|build)\s*[:=]\s*\d+(?:\.\d+){3}\b"#,
        #"(?i)\b(?:Chrome|Safari|GFN-PC|NVIDIACEFClient)/\d+(?:\.\d+){3}\b"#
    ].map { try! NSRegularExpression(pattern: $0) }

    static func sanitize(_ raw: String) -> String {
        let markers = Markers(in: raw)
        guard !markers.isEmpty else { return raw }
        // Both version patterns need dots.
        let protectedVersions = markers.contains(.dot)
            ? protectingSemanticVersions(in: raw)
            : ProtectedText(value: raw, replacements: [:])
        let value = rules.reduce(protectedVersions.value) { value, rule in
            markers.isSuperset(of: rule.needs) ? rule.apply(to: value) : value
        }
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
        redactedBody(data, headers: headers, keepingFirst: .max).text
    }

    /// The redacted body, of which the caller keeps only the first `limit` characters. Those are the
    /// same as without a limit. A large JSON body is cut between values before redaction, so the
    /// work follows what is kept, a cut never splits a secret, and what was not processed is absent
    /// (`isComplete` is then false).
    static func redactedBody(
        _ data: Data?,
        headers: [String: String],
        keepingFirst limit: Int
    ) -> (text: String, isComplete: Bool) {
        guard let data, !data.isEmpty else { return ("<empty>", true) }
        let contentType = headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value.lowercased() ?? ""

        if contentType.contains("json") || data.first == 123 || data.first == 91 {
            if let object = try? JSONSerialization.jsonObject(with: data),
               let redacted = redactedJSON(object, keepingFirst: limit) {
                return redacted
            }
        }

        if contentType.contains("application/x-www-form-urlencoded"),
           let raw = String(data: data, encoding: .utf8) {
            var components = URLComponents()
            components.percentEncodedQuery = raw
            if let items = components.queryItems {
                return (items.map { item in
                    let normalized = normalizedKey(item.name)
                    let value = item.value ?? ""
                    if sensitiveKeys.contains(normalized) {
                        return "\(item.name)=[REDACTED]"
                    }
                    if identifierKeys.contains(normalized) {
                        return "\(item.name)=\(fingerprint(value, label: "ID"))"
                    }
                    return "\(item.name)=\(sanitize(value))"
                }.joined(separator: "&"), true)
            }
        }

        guard let text = String(data: data, encoding: .utf8) else {
            return ("<binary \(data.count) bytes>", true)
        }
        return (sanitize(text), true)
    }

    static func fingerprint(_ value: String, label: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        let short = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        return "[\(label):\(short)]"
    }

    /// Counts down the output still wanted while walking a JSON tree in output order.
    private struct OutputBudget {
        var remaining: Int
        /// Containers open where the walk stopped, or nil when it reached the end.
        var stoppedAtDepth: Int?

        mutating func spend(_ characters: Int, depth: Int) {
            remaining -= characters + 2 * depth
        }

        mutating func shouldStop(depth: Int) -> Bool {
            guard remaining <= 0 else { return false }
            if stoppedAtDepth == nil { stoppedAtDepth = depth }
            return true
        }
    }

    private static func redactedJSON(_ object: Any, keepingFirst limit: Int) -> (text: String, isComplete: Bool)? {
        // Redaction can shorten the text after the walk, so start above the limit.
        var size = limit.multipliedReportingOverflow(by: 2).overflow ? Int.max : limit * 2
        while true {
            var budget = OutputBudget(remaining: size)
            let redacted = redactJSONObject(object, depth: 1, budget: &budget)
            guard JSONSerialization.isValidJSONObject(redacted),
                  let data = try? JSONSerialization.data(
                      withJSONObject: redacted,
                      options: [.prettyPrinted, .sortedKeys]
                  ),
                  let serialized = String(data: data, encoding: .utf8) else { return nil }
            let text = sanitize(serialized)
            guard let depth = budget.stoppedAtDepth else { return (text, true) }
            // Where the walk stopped, the open containers are closed. Those closing lines are not
            // part of the real body, so the kept characters must all come before them.
            let closingLines = depth * (depth + 1) + 2
            if text.count >= limit + closingLines { return (text, false) }
            size = size.multipliedReportingOverflow(by: 2).overflow ? Int.max : size * 2
        }
    }

    private static func redactJSONObject(
        _ value: Any,
        key: String? = nil,
        depth: Int,
        budget: inout OutputBudget
    ) -> Any {
        if let key {
            let normalized = normalizedKey(key)
            var replacement: String?
            if sensitiveKeys.contains(normalized) {
                replacement = "[REDACTED]"
            } else if identifierKeys.contains(normalized) {
                replacement = fingerprint(String(describing: value), label: "ID")
            } else if personalKeys.contains(normalized) {
                replacement = "[REDACTED_PII]"
            }
            if let replacement {
                budget.spend(replacement.utf16.count, depth: 0)
                return replacement
            }
        }

        if let dictionary = value as? [String: Any] {
            var redacted: [String: Any] = [:]
            for (childKey, child) in dictionary.sorted(by: { isWrittenBefore($0.key, $1.key) }) {
                if budget.shouldStop(depth: depth) { break }
                budget.spend(childKey.utf16.count + 7, depth: depth)
                redacted[childKey] = redactJSONObject(child, key: childKey, depth: depth + 1, budget: &budget)
            }
            return redacted
        }
        if let array = value as? [Any] {
            var redacted: [Any] = []
            for child in array {
                if budget.shouldStop(depth: depth) { break }
                budget.spend(2, depth: depth)
                redacted.append(redactJSONObject(child, depth: depth + 1, budget: &budget))
            }
            return redacted
        }
        if let string = value as? String {
            let redacted = sanitize(string)
            budget.spend(redacted.utf16.count + 2, depth: 0)
            return redacted
        }
        budget.spend(1, depth: 0)
        return value
    }

    /// The order `JSONSerialization.WritingOptions.sortedKeys` writes keys in. If a system ever used
    /// another order, a cut body would miss other values than expected, but nothing unredacted
    /// would appear.
    private static func isWrittenBefore(_ key: String, _ other: String) -> Bool {
        key.compare(
            other,
            options: [.caseInsensitive, .numeric, .forcedOrdering],
            locale: rootLocale
        ) == .orderedAscending
    }

    private static let rootLocale = Locale(identifier: "")

    private static func normalizedKey(_ key: String) -> String {
        key.lowercased().filter(\.isLetter)
    }

    private static func replacingMatches(in value: String, regex: NSRegularExpression, label: String) -> String {
        let range = NSRange(value.startIndex..., in: value)
        var result = ""
        var copied = value.startIndex
        for match in regex.matches(in: value, range: range) {
            guard let matched = Range(match.range, in: value) else { continue }
            result += value[copied..<matched.lowerBound]
            result += fingerprint(String(value[matched]), label: label)
            copied = matched.upperBound
        }
        return result + value[copied...]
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
        var protected = ProtectedText(value: raw, replacements: [:])
        var nextIndex = 0
        for regex in versionRegexes {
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

/// One recorded request, in the shape the in-app log needs to draw a row without re-parsing the
/// rendered text. The rendered form stays authoritative for export; this is a header for it.
struct DiagnosticsTraceEntry: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let source: String
    let method: String
    let url: String
    let statusCode: Int
    let durationMs: Int
    let failed: Bool
    let rendered: String

    /// Last two path components, which is usually the only part that differs between calls.
    var shortPath: String {
        guard let components = URL(string: url)?.pathComponents.filter({ $0 != "/" }), !components.isEmpty else {
            return url
        }
        return components.suffix(2).joined(separator: "/")
    }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }
        return source.lowercased().contains(trimmed)
            || url.lowercased().contains(trimmed)
            || method.lowercased().contains(trimmed)
            || String(statusCode).contains(trimmed)
    }
}

/// Redacts and keeps recent requests. `record` only queues the raw exchange, so a caller gets its
/// response without waiting for redaction. The raw exchange stays private to this type until the
/// worker has redacted it; the readers wait for everything recorded before they were called.
final class DiagnosticsHTTPTraceStore: @unchecked Sendable {
    static let shared = DiagnosticsHTTPTraceStore()

    private struct Body {
        var data: Data?
        let byteCount: Int

        init(_ data: Data?) {
            self.data = data
            byteCount = data?.count ?? 0
        }
    }

    private struct Exchange {
        let date: Date
        let source: String
        let request: URLRequest
        let response: HTTPURLResponse?
        let duration: TimeInterval
        let errorDescription: String?
        var requestBody: Body
        var responseBody: Body

        var heldBytes: Int { (requestBody.data?.count ?? 0) + (responseBody.data?.count ?? 0) }

        mutating func dropBodies() {
            requestBody.data = nil
            responseBody.data = nil
        }
    }

    private let maximumEntries = 180
    private let maximumStoredBytes = 700_000
    private let maximumBodyCharacters = 24_000
    private let maximumPendingBodyBytes: Int

    // Guarded by `lock`.
    private let lock = NSLock()
    private var pending: [Exchange] = []
    private var pendingBodyBytes = 0

    // Used only on `worker`, a serial queue.
    private let worker: DispatchQueue
    private var traceEntries: [DiagnosticsTraceEntry] = []
    private var storedBytes = 0

    init(
        maximumPendingBodyBytes: Int = 8_000_000,
        worker: DispatchQueue = DispatchQueue(
            label: "OpenNOW.DiagnosticsHTTPTrace",
            qos: .utility,
            autoreleaseFrequency: .workItem
        )
    ) {
        self.maximumPendingBodyBytes = maximumPendingBodyBytes
        self.worker = worker
    }

    /// Entries keep the order of these calls. When the worker falls behind, the oldest waiting
    /// exchanges lose their bodies first, which the log then says; those are also the first that
    /// `maximumStoredBytes` would evict. Status, headers and timing are always kept.
    func record(
        source: String,
        request: URLRequest,
        response: HTTPURLResponse?,
        responseData: Data?,
        duration: TimeInterval,
        error: Error?
    ) {
        var headersOnly = request
        headersOnly.httpBody = nil
        let errorDescription = error?.localizedDescription
        lock.withLock {
            // Dated in here so that dates follow the order of the entries.
            let exchange = Exchange(
                date: Date(),
                source: source,
                request: headersOnly,
                response: response,
                duration: duration,
                errorDescription: errorDescription,
                requestBody: Body(request.httpBody),
                responseBody: Body(responseData)
            )
            pending.append(exchange)
            pendingBodyBytes += exchange.heldBytes
            // The store would evict these as soon as the newer ones were redacted.
            while pending.count > maximumEntries {
                pendingBodyBytes -= pending.removeFirst().heldBytes
            }
            var index = 0
            while pendingBodyBytes > maximumPendingBodyBytes {
                pendingBodyBytes -= pending[index].heldBytes
                pending[index].dropBodies()
                index += 1
            }
            worker.async { self.redactNextPending() }
        }
    }

    private func redactNextPending() {
        let next: Exchange? = lock.withLock {
            guard !pending.isEmpty else { return nil }
            let exchange = pending.removeFirst()
            pendingBodyBytes -= exchange.heldBytes
            return exchange
        }
        if let next { store(next) }
    }

    /// Runs after every exchange recorded so far. `pending` limits that wait to its bytes and entries,
    /// not to what is kept of them: a body that is not JSON is still redacted in full.
    private func afterPending<T: Sendable>(_ read: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            worker.async(qos: .userInitiated, flags: .enforceQoS) { continuation.resume(returning: read()) }
        }
    }

    private func store(_ exchange: Exchange) {
        let request = exchange.request
        let response = exchange.response
        let requestHeaders = request.allHTTPHeaderFields ?? [:]
        let responseHeaders = response?.allHeaderFields.reduce(into: [String: String]()) { partial, item in
            partial[String(describing: item.key)] = String(describing: item.value)
        } ?? [:]
        let url = DiagnosticsSanitizer.sanitize(request.url?.absoluteString ?? "unknown")
        let rendered = DiagnosticsSanitizer.sanitize(
            """
            --- api request ---
            time=\(ISO8601DateFormatter().string(from: exchange.date)) source=\(exchange.source) durationMs=\(Int(exchange.duration * 1_000))
            \(request.httpMethod ?? "GET") \(url)
            request.headers
            \(DiagnosticsSanitizer.redactedHeaders(requestHeaders))
            request.body bytes=\(exchange.requestBody.byteCount)
            \(redacted(exchange.requestBody, headers: requestHeaders))
            response.status=\(response?.statusCode ?? -1) bytes=\(exchange.responseBody.byteCount)
            response.headers
            \(DiagnosticsSanitizer.redactedHeaders(responseHeaders))
            response.body
            \(redacted(exchange.responseBody, headers: responseHeaders))
            transport.error=\(exchange.errorDescription.map(DiagnosticsSanitizer.sanitize) ?? "none")
            """
        )

        traceEntries.append(
            DiagnosticsTraceEntry(
                date: exchange.date,
                source: exchange.source,
                method: request.httpMethod ?? "GET",
                url: url,
                statusCode: response?.statusCode ?? -1,
                durationMs: Int(exchange.duration * 1_000),
                failed: exchange.errorDescription != nil || !(200...299).contains(response?.statusCode ?? 0),
                rendered: rendered
            )
        )
        storedBytes += rendered.utf8.count
        while traceEntries.count > maximumEntries || storedBytes > maximumStoredBytes {
            storedBytes -= traceEntries.removeFirst().rendered.utf8.count
        }
    }

    /// Newest first, because that is the one you came to look at.
    func recentEntries() async -> [DiagnosticsTraceEntry] {
        await afterPending { self.traceEntries.reversed() }
    }

    func export() async -> String {
        await afterPending { [self] in
            guard !traceEntries.isEmpty else { return "entries=0" }
            return "entries=\(traceEntries.count) maxEntries=\(maximumEntries) maxStoredBytes=\(maximumStoredBytes)\n"
                + traceEntries.map(\.rendered).joined(separator: "\n")
        }
    }

    private func redacted(_ body: Body, headers: [String: String]) -> String {
        if body.data == nil, body.byteCount > 0 {
            return "<omitted \(body.byteCount) bytes: too many responses waiting>"
        }
        let (text, isComplete) = DiagnosticsSanitizer.redactedBody(
            body.data,
            headers: headers,
            keepingFirst: maximumBodyCharacters
        )
        guard text.count > maximumBodyCharacters else { return text }
        // The full length is unknown when the rest was never redacted.
        return String(text.prefix(maximumBodyCharacters))
            + "\n[TRUNCATED bodyChars\(isComplete ? "=\(text.count)" : ">\(maximumBodyCharacters)")]"
    }
}

enum DiagnosticsHTTPRecorder {
    static func data(
        for request: URLRequest,
        using session: URLSession,
        source: String,
        store: DiagnosticsHTTPTraceStore = .shared
    ) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        do {
            let (data, response) = try await session.data(for: request)
            store.record(
                source: source,
                request: request,
                response: response as? HTTPURLResponse,
                responseData: data,
                duration: Date().timeIntervalSince(startedAt),
                error: nil
            )
            return (data, response)
        } catch {
            store.record(
                source: source,
                request: request,
                response: nil,
                responseData: nil,
                duration: Date().timeIntervalSince(startedAt),
                error: error
            )
            throw error
        }
    }
}

enum DiagnosticsPasteClient {
    private static let endpoint = URL(string: "https://paste.rtech.support/upload/opennow-ios-diagnostics.txt")!

    static func upload(_ diagnostics: String) async throws -> URL {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "PUT"
        request.timeoutInterval = 45
        request.setValue("text/plain; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("OpenNOW-iOS-Diagnostics/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("604800", forHTTPHeaderField: "Linx-Expiry")
        request.setValue("yes", forHTTPHeaderField: "Linx-Randomize")
        request.httpBody = DiagnosticsSanitizer.sanitize(diagnostics).data(using: .utf8)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 60
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let (data, response) = try await URLSession(configuration: configuration).data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(
                domain: "OpenNOW.DiagnosticsPaste",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "The log paste service rejected the upload."]
            )
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: raw), url.scheme == "https", url.host == "paste.rtech.support" else {
            throw NSError(
                domain: "OpenNOW.DiagnosticsPaste",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "The log paste service returned an invalid link."]
            )
        }
        return url
    }
}
