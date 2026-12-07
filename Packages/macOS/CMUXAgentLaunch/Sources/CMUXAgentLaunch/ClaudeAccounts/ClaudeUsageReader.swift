import Foundation

// Vmux Claude account switch, part 1 of 5: reading what the server says about an account.
//
// Two sources only, both server data (the `/usage` report does not follow the login slot and
// `claude auth status` shows a shared email, so neither can tell slots apart):
// - the `rate_limit_event` line of a one-turn `claude -p --output-format stream-json` probe;
// - the API error record Claude writes into the transcript when a turn fails
//   (`quotaLimits`, `apiErrorParams.rate_limit_info`).
// No window is assumed present: captures of 12 Nov 2026 carried only `seven_day`.

/// One usage window of an account, as the server reported it.
public struct ClaudeUsageWindow: Codable, Equatable, Sendable {
    /// The window's name (`seven_day`, `five_hour`, ...).
    public var kind: String
    /// Fraction of the window used, 0 to 1 (1 means exhausted).
    public var utilization: Double
    /// When the window resets, seconds since 1970; nil when the server gave no time.
    public var resetsAt: Double?

    /// Creates a window from explicit values.
    public init(kind: String, utilization: Double, resetsAt: Double?) {
        self.kind = kind
        self.utilization = utilization
        self.resetsAt = resetsAt
    }
}

/// What one server reply says about an account's usage.
public struct ClaudeUsageReading: Codable, Equatable, Sendable {
    /// Whether the server refused the request because a limit is reached.
    public var rejected: Bool
    /// Reset of the limit the server named (`rateLimitType`), seconds since 1970.
    public var resetsAt: Double?
    /// The limit the server named, for example `seven_day`.
    public var limitType: String?
    /// Every window the reply carried; may be empty.
    public var windows: [ClaudeUsageWindow]

    /// Creates a reading from explicit values.
    public init(rejected: Bool, resetsAt: Double?, limitType: String?, windows: [ClaudeUsageWindow]) {
        self.rejected = rejected
        self.resetsAt = resetsAt
        self.limitType = limitType
        self.windows = windows
    }
}

/// How the last API failure of a session's transcript reads.
public enum ClaudeTurnFailure: Equatable, Sendable {
    /// A real usage limit: the server's quota status is `rejected` (amendment A).
    case usageLimit(recordID: String, resetsAt: Double?, limitType: String?, at: Double?)
    /// The account's login no longer works: it needs the owner's login again.
    case loginDead(recordID: String, error: String, at: Double?)
    /// Any other failure (a burst 429, an overloaded server): never a reason to move.
    case other(recordID: String, error: String)

    /// The transcript record's id (Claude's `uuid`), the key a decision is stored under.
    public var recordID: String {
        switch self {
        case let .usageLimit(id, _, _, _), let .loginDead(id, _, _), let .other(id, _): return id
        }
    }

    /// When the failed turn was written, seconds since 1970; nil when unknown.
    public var at: Double? {
        switch self {
        case let .usageLimit(_, _, _, at), let .loginDead(_, _, at): return at
        case .other: return nil
        }
    }
}

/// Parses server usage data from probe output and transcript records.
public enum ClaudeUsageReader {
    /// Errors that mean the login itself is dead, from Claude's `StopFailure` error values.
    static let loginDeadErrors: Set<String> = ["authentication_failed", "oauth_org_not_allowed", "account_on_hold"]

    /// Reads a `rate_limit_info` object (probe event, or a transcript error's `apiErrorParams`).
    /// Windows come from `unifiedWindows`; the top-level `utilization` is used only when that
    /// map is absent, since it is missing on a rejected account (capture `haiku-1`).
    public static func reading(rateLimitInfo info: [String: Any]) -> ClaudeUsageReading? {
        guard let status = info["status"] as? String else { return nil }
        let rejected = status == "rejected"
        let limitType = info["rateLimitType"] as? String
        let resetsAt = number(info["resetsAt"])
        var windows: [ClaudeUsageWindow] = []
        if let unified = info["unifiedWindows"] as? [String: Any] {
            for (kind, value) in unified {
                guard let window = value as? [String: Any] else { continue }
                let refused = (window["status"] as? String) == "rejected"
                guard let used = number(window["utilization"]) ?? (refused ? 1 : nil) else { continue }
                windows.append(ClaudeUsageWindow(kind: kind, utilization: used, resetsAt: number(window["resetsAt"])))
            }
        } else if let kind = limitType, let used = number(info["utilization"]) ?? (rejected ? 1 : nil) {
            windows.append(ClaudeUsageWindow(kind: kind, utilization: used, resetsAt: resetsAt))
        }
        windows.sort { $0.kind < $1.kind }
        return ClaudeUsageReading(rejected: rejected, resetsAt: resetsAt, limitType: limitType, windows: windows)
    }

    /// Reads the last `rate_limit_event` of a stream-json probe's stdout lines; nil without one.
    public static func reading(streamJSONLines lines: [String]) -> ClaudeUsageReading? {
        for line in lines.reversed() {
            guard let event = object(line), event["type"] as? String == "rate_limit_event",
                  let info = event["rate_limit_info"] as? [String: Any] else { continue }
            return reading(rateLimitInfo: info)
        }
        return nil
    }

    /// The last API failure of a main-thread transcript, or nil when the last assistant record
    /// is a normal reply (the session went on after its failure) or there is none.
    public static func lastFailure(transcriptLines lines: [String]) -> ClaudeTurnFailure? {
        for line in lines.reversed() {
            guard let record = object(line), record["type"] as? String == "assistant",
                  record["isSidechain"] as? Bool != true else { continue }
            guard record["isApiErrorMessage"] as? Bool == true else { return nil }
            return failure(of: record, line: line)
        }
        return nil
    }

    /// The failure of one transcript record, found by its id; nil when no record has that id.
    public static func failure(recordID: String, transcriptLines lines: [String]) -> ClaudeTurnFailure? {
        for line in lines.reversed() where line.contains(recordID) {
            guard let record = object(line), record["uuid"] as? String == recordID,
                  record["isApiErrorMessage"] as? Bool == true else { continue }
            return failure(of: record, line: line)
        }
        return nil
    }

    /// Classifies one API error record: amendment A, only a `rejected` quota is a real limit.
    static func failure(of record: [String: Any], line: String) -> ClaudeTurnFailure {
        let id = record["uuid"] as? String ?? line
        let error = record["error"] as? String ?? ""
        let at = (record["timestamp"] as? String).flatMap(epochSeconds(iso:))
        let quota = record["quotaLimits"] as? [String: Any]
        let info = (record["apiErrorParams"] as? [String: Any])?["rate_limit_info"] as? [String: Any]
        if let limit = [quota, info].compactMap({ $0 }).first(where: { $0["status"] as? String == "rejected" }) {
            return .usageLimit(recordID: id, resetsAt: number(limit["resetsAt"]), limitType: limit["rateLimitType"] as? String, at: at)
        }
        // A Cloudflare block page is the network refusing the request, not the login dying.
        if networkBlock(line) { return .other(recordID: id, error: "network_block") }
        if loginDeadErrors.contains(error) { return .loginDead(recordID: id, error: error, at: at) }
        return .other(recordID: id, error: error)
    }

    /// Whether an error text is Cloudflare's block page. Live run 3 (13 Nov 2026): a 403
    /// "Attention Required! | Cloudflare" was shown by Claude as "Please run /login" with
    /// error `authentication_failed`; three healthy logins were marked dead and 12 sessions
    /// parked. Such a block passes by itself and says nothing about the account.
    public static func networkBlock(_ text: String) -> Bool {
        text.contains("Cloudflare") || text.contains("Attention Required")
    }

    /// Whether a limit binds one model only, not the whole login. Live run 2 (12 Nov 2026):
    /// the Fable limit came as `rateLimitType` "seven_day_overage_included" with `apiError`
    /// "model_requires_usage_credits" while Opus kept working. The account-wide windows are
    /// `seven_day` and `five_hour`; any other named type is taken as model-scoped.
    public static func isModelScoped(limitType: String?, apiError: String? = nil) -> Bool {
        if apiError == "model_requires_usage_credits" { return true }
        guard let limitType, !limitType.isEmpty else { return false }
        return !["seven_day", "five_hour"].contains(limitType)
    }

    /// The model family (`fable`, `opus`, `haiku`...) of the session's last real reply; nil
    /// when none (the error records carry the model `<synthetic>`).
    public static func lastModelFamily(transcriptLines lines: [String]) -> String? {
        for line in lines.reversed() where line.contains("\"model\"") {
            guard let record = object(line), record["type"] as? String == "assistant", record["isSidechain"] as? Bool != true,
                  let model = (record["message"] as? [String: Any])?["model"] as? String, model.hasPrefix("claude-") else { continue }
            let parts = model.split(separator: "-")
            return parts.count > 1 ? String(parts[1]) : nil
        }
        return nil
    }

    /// The model family named by the limit message of the transcript's last failure ("You've
    /// hit your Fable limit" gives `fable`); nil for an account-wide message ("5-hour limit",
    /// "weekly limit", "usage limit") or no failure. For a session with no real reply yet,
    /// whose model is otherwise unknown: without it a Fable limit marked the whole account
    /// out (14 Nov 2026, 17:37, account 3 until 19 Nov).
    public static func limitModelFamily(transcriptLines lines: [String]) -> String? {
        for line in lines.reversed() {
            guard let record = object(line), record["type"] as? String == "assistant",
                  record["isSidechain"] as? Bool != true else { continue }
            guard record["isApiErrorMessage"] as? Bool == true,
                  let match = line.range(of: #"(hit|reached) your [A-Za-z]+ limit"#, options: .regularExpression) else { return nil }
            let family = line[match].split(separator: " ")[2].lowercased()
            return accountWideLimitWords.contains(family) ? nil : family
        }
        return nil
    }

    /// Words before "limit" that name an account-wide limit, not a model.
    static let accountWideLimitWords: Set<String> = ["usage", "weekly", "session", "daily", "monthly", "rate", "plan", "spend", "spending", "organization"]

    /// Whether the session's last turn is over: scanning back over the main thread, a
    /// `turn_duration` record comes before any prompt or reply. False while a turn runs (the
    /// last such record is a `user` or `assistant` one) and for an empty transcript. Seen on
    /// 17 live transcripts, 12 Nov 2026: Claude writes `turn_duration` at every turn end.
    public static func turnEnded(transcriptLines lines: [String]) -> Bool {
        for line in lines.reversed() {
            guard line.contains("\"turn_duration\"") || line.contains("\"type\":\"user\"") || line.contains("\"type\":\"assistant\""),
                  let record = object(line), record["isSidechain"] as? Bool != true else { continue }
            switch record["type"] as? String {
            case "system" where record["subtype"] as? String == "turn_duration": return true
            case "user", "assistant": return false
            default: continue
            }
        }
        return false
    }

    /// Reads the last `maxBytes` of a file as whole lines (a partial first line is dropped).
    public static func tailLines(ofFileAt path: String, maxBytes: UInt64 = 1_024 * 1_024) -> [String] {
        // The read's NSData (up to maxBytes) is autoreleased: drained here, a caller reading
        // many transcripts in one pass (the account watcher: one or two tails per live
        // session) holds one tail at a time, not all of them until its own pool drains.
        // The returned lines are native Swift strings, freed by ARC.
        autoreleasepool {
            guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            let from = size > maxBytes ? size - maxBytes : 0
            try? handle.seek(toOffset: from)
            let data = (try? handle.readToEnd()) ?? Data()
            var lines = data.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
            if from > 0, !lines.isEmpty { lines.removeFirst() }
            return lines
        }
    }

    /// Parses Claude's ISO 8601 timestamps, with or without fractional seconds.
    static func epochSeconds(iso: String) -> Double? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: iso) { return date.timeIntervalSince1970 }
        return ISO8601DateFormatter().date(from: iso)?.timeIntervalSince1970
    }

    private static func object(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
