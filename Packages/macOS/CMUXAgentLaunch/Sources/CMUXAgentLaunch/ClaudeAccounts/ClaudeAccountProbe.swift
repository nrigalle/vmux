import Foundation

// Vmux Claude account switch, part 4 of 5: the one-turn haiku probe.
//
// `claude -p --safe-mode --model haiku ...` on one account, in an empty folder, with a clean
// environment (no ANTHROPIC_*, no CMUX_*), reading only the `rate_limit_event` line. On an
// account that is out it exits 1 with status "rejected", which is still a reading. Cost: one
// tiny haiku turn; the engine asks at most once per account per 10 minutes.

/// Asks the server about one account.
public protocol ClaudeAccountProbing: Sendable {
    /// Probes one account; blocks until an answer or the timeout.
    func probe(_ account: ClaudeAccount) -> ClaudeProbeResult
}

/// Probes with the real Claude binary.
public struct ClaudeAccountProbe: ClaudeAccountProbing {
    /// The real Claude executable (never cmux's wrapper).
    public var executable: String
    /// Longest wait for one probe, seconds. A launch waits for it, so it stays short.
    public var timeout: Double = 60
    /// Variables copied from this process; everything else is left out.
    static let keptVariables = ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "PATH"]

    /// A probe running `executable`.
    public init(executable: String) {
        self.executable = executable
    }

    /// The real Claude binary: `$VMUX_CLAUDE_BIN`, else the usual install places.
    public static func defaultExecutable(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let candidates = [environment["VMUX_CLAUDE_BIN"], home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The probe's arguments and environment for an account (also what tests check).
    public func invocation(for account: ClaudeAccount, environment: [String: String] = ProcessInfo.processInfo.environment) -> (arguments: [String], environment: [String: String]) {
        var clean: [String: String] = ["TERM": "dumb"]
        for key in Self.keptVariables { clean[key] = environment[key] }
        if let dir = account.directory { clean[ClaudeAccountStore.slotVariable] = dir }
        let arguments = ["-p", "--safe-mode", "--model", "haiku", "--no-session-persistence",
                         "--output-format", "stream-json", "--verbose", "Reply with the single word ok."]
        return (arguments, clean)
    }

    /// Runs the probe and classifies its output.
    public func probe(_ account: ClaudeAccount) -> ClaudeProbeResult {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-claude-probe-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return .failed("no temp folder") }
        defer { try? FileManager.default.removeItem(at: folder) }
        let (arguments, environment) = invocation(for: account)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        let output = folder.appendingPathComponent("out.jsonl")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        guard let sink = try? FileHandle(forWritingTo: output) else { return .failed("no output file") }
        process.standardOutput = sink
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failed("cannot start claude") }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if process.isRunning {
            // SIGTERM, then SIGKILL after 2 s: a probe never waits for ever (review P1-2).
            process.terminate()
            let grace = Date().addingTimeInterval(2)
            while process.isRunning, Date() < grace { Thread.sleep(forTimeInterval: 0.05) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            try? sink.close()
            return .failed("timeout")
        }
        try? sink.close()
        let lines = ((try? String(contentsOf: output, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return Self.classify(lines)
    }

    /// Classifies probe output: a rate-limit reading, a dead login, or no answer.
    public static func classify(_ lines: [String]) -> ClaudeProbeResult {
        if let reading = ClaudeUsageReader.reading(streamJSONLines: lines) { return .reading(reading) }
        for line in lines.reversed() {
            guard let result = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  result["type"] as? String == "result" else { continue }
            let status = (result["api_error_status"] as? NSNumber)?.intValue
            // A Cloudflare block page (403) is the network, not the login: no answer this time.
            if ClaudeUsageReader.networkBlock(result["result"] as? String ?? "") { return .failed("network block") }
            let text = (result["result"] as? String ?? "").lowercased()
            if status == 401 || status == 403 || text.contains("login") || text.contains("authenticat") { return .needsLogin }
            return .failed("no rate_limit_event")
        }
        return .failed("no output")
    }
}

/// Runs several probes at once and returns their results in input order.
enum ClaudeAccountProbeBatch {
    /// Probes every account in parallel (at most one process per account).
    static func run(_ accounts: [ClaudeAccount], with prober: some ClaudeAccountProbing) -> [ClaudeProbeResult] {
        let box = ResultBox(count: accounts.count)
        DispatchQueue.concurrentPerform(iterations: accounts.count) { index in
            box.set(index, prober.probe(accounts[index]))
        }
        return box.values
    }

    /// Lock-protected result slots for the parallel probes.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var slots: [ClaudeProbeResult]

        init(count: Int) { slots = Array(repeating: .failed("not run"), count: count) }

        func set(_ index: Int, _ value: ClaudeProbeResult) {
            lock.lock()
            slots[index] = value
            lock.unlock()
        }

        var values: [ClaudeProbeResult] {
            lock.lock()
            defer { lock.unlock() }
            return slots
        }
    }
}
