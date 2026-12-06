import CMUXAgentLaunch
import Foundation

/// A clock the tests move by hand, seconds since 1970.
final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double

    init(_ start: Double) { value = start }

    var now: Double {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ time: Double) {
        lock.lock()
        value = time
        lock.unlock()
    }
}

/// A probe that always claims "plenty left" (amendment B's lying probe), and counts its calls.
final class LyingProber: ClaudeAccountProbing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [String] = []
    let clock: FakeClock

    init(clock: FakeClock) { self.clock = clock }

    func probe(_ account: ClaudeAccount) -> ClaudeProbeResult {
        lock.lock()
        calls.append(account.id)
        lock.unlock()
        return .reading(ClaudeUsageReading(rejected: false, resetsAt: nil, limitType: nil, windows: [
            ClaudeUsageWindow(kind: "seven_day", utilization: 0, resetsAt: clock.now + 7 * 86_400),
        ]))
    }
}

/// A probe with a fixed answer per account id.
struct TableProber: ClaudeAccountProbing {
    let answers: [String: ClaudeProbeResult]

    func probe(_ account: ClaudeAccount) -> ClaudeProbeResult {
        answers[account.id] ?? .failed("no answer")
    }
}

/// A throwaway `~/.vmux/claude-accounts` with numbered slot folders.
struct TempAccounts {
    let root: URL
    let store: ClaudeAccountStore

    init(slots: Int, includeDefault: Bool = true, enabled: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-accounts-test-\(UUID().uuidString)")
        for slot in 1...max(slots, 1) where slots > 0 {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(String(slot)), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = ClaudeAccountStore(root: root)
        try store.save(ClaudeAccountSettings(enabled: enabled, includeDefaultLogin: includeDefault))
    }

    /// The environment of a Claude process running on `account`.
    func environment(on account: ClaudeAccount) -> [String: String] {
        account.directory.map { [ClaudeAccountStore.slotVariable: $0] } ?? [:]
    }

    /// Writes a transcript whose last turn failed with a real usage limit; returns its path.
    /// `at` is when the record was written (default 12 Nov 16:00 UTC): records older than 15 min
    /// are ignored, so long fake-clock runs pass their clock.
    func transcript(recordID: String, resetsAt: Double, at: Double = 1_794_499_200) throws -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: at))
        let line = #"{"uuid":"\#(recordID)","timestamp":"\#(stamp)","type":"assistant","isSidechain":false,"isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":\#(resetsAt),"rateLimitType":"seven_day"}}"#
        return try write(lines: [line], name: recordID)
    }

    /// Writes transcript lines to a file; returns its path.
    func write(lines: [String], name: String) throws -> String {
        let url = root.appendingPathComponent("transcript-\(name).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    /// The lines of `switch.log`.
    var log: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("switch.log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// A service on this store, with `prober` and `clock`.
    func service(prober: any ClaudeAccountProbing, clock: FakeClock) -> ClaudeAccountService {
        var service = ClaudeAccountService(store: store, prober: prober)
        service.clock = { clock.now }
        return service
    }
}
