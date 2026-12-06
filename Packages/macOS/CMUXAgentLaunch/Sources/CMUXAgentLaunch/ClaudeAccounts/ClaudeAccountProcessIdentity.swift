import Darwin
import Foundation

/// Which process is the failed Claude of a session (live run 1, 12 Nov 2026).
///
/// The mover cannot trust `CMUX_CLAUDE_PID` from its own environment: run by hand or by a
/// watcher from inside another Claude pane, that variable names the caller's Claude. In live
/// run 1 it named the coordinator's own Claude, so the pane check passed on the wrong process
/// and `left-running` listed that Claude's MCP servers. The hook record of the session names
/// the process its hooks ran in, with its start time; that is the identity used.
public enum ClaudeAccountProcessIdentity {
    /// The failed Claude's pid, or nil when it is not running any more (or cannot be told).
    /// - Parameters:
    ///   - recordPID: The pid in the session's hook record.
    ///   - recordStartSeconds: That process's start time in the record (seconds since 1970).
    ///   - eventPID: `CMUX_CLAUDE_PID` from the mover's environment, used only when the record
    ///     has no pid and only if it is still running.
    ///   - startSeconds: Reads a live process's start time; nil when no such process.
    public static func failedProcessPID(recordPID: Int32?, recordStartSeconds: Int64?, eventPID: Int32?, startSeconds: (Int32) -> Int64?) -> Int32? {
        if let recordPID, recordPID > 0 {
            guard let started = startSeconds(recordPID) else { return nil }
            if let recordStartSeconds, recordStartSeconds != started { return nil }
            return recordPID
        }
        guard let eventPID, eventPID > 0, startSeconds(eventPID) != nil else { return nil }
        return eventPID
    }

    /// A live process's start time, seconds since 1970; nil when no process has that pid.
    public static func startSeconds(of pid: Int32) -> Int64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int64(info.pbi_start_tvsec)
    }

    /// A process's current working folder, from the kernel; nil for a process of another
    /// user or one that ended. An adopted session resumes there (its transcript's folder).
    public static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}

/// A live Claude process found by its command line (14 Nov 2026).
///
/// A session's hook record can be wrong after a move: the replaced process's SessionEnd can
/// arrive after the new process registered and remove its record (a later hook then writes
/// one with no pid), or the record can keep the old pid and the old account. The watcher then
/// did not see the session any more, and once blamed account 2 for account 4's limit. The
/// process table is the ground truth: which process resumes the session, in which pane, on
/// which account.
public struct ClaudeLiveProcess: Equatable, Sendable {
    public var pid: Int32
    /// Start time, seconds since 1970.
    public var startSeconds: Int64
    /// Only ``ClaudeAccountProcessIdentity/keptVariables`` of its environment: the whole
    /// environment holds secrets and is never kept.
    public var environment: [String: String]
    /// Its command line, program first (kept in memory only): an adopted session resumes
    /// with the same flags.
    public var arguments: [String]

    /// Creates a live process from explicit values.
    public init(pid: Int32, startSeconds: Int64, environment: [String: String], arguments: [String] = []) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.environment = environment
        self.arguments = arguments
    }

    /// Whether the process runs in the pane `surfaceID` (the pane's own variable).
    public func isIn(surfaceID: String) -> Bool {
        environment[ClaudeAccountProcessIdentity.surfaceVariable]?.caseInsensitiveCompare(surfaceID) == .orderedSame
    }
}

extension ClaudeAccountProcessIdentity {
    /// The variable a Vmux pane gives its processes: the pane's surface id.
    public static let surfaceVariable = "CMUX_SURFACE_ID"
    /// The variable a Vmux pane gives its processes for its workspace.
    public static let workspaceVariable = "CMUX_WORKSPACE_ID"
    /// The variables kept from a process's environment: its Claude login and its pane.
    static let keptVariables: Set<String> = [ClaudeAccountStore.slotVariable, ClaudeAccountStore.chosenVariable, "CLAUDE_CONFIG_DIR", surfaceVariable, workspaceVariable]

    /// Splits the kernel's `KERN_PROCARGS2` block: a 4-byte argument count, the executable
    /// path, padding zeros, that many arguments, then the environment as `KEY=value` strings.
    /// Pure. Nil for a block too short or with no argument. Only ``keptVariables`` are returned.
    public static func parse(processArguments bytes: [UInt8]) -> (arguments: [String], environment: [String: String])? {
        parse(processArguments: bytes, keeping: keptVariables)
    }

    /// The same, keeping only the variables named in `keys` (never the whole environment,
    /// which holds secrets).
    public static func parse(processArguments bytes: [UInt8], keeping keys: Set<String>) -> (arguments: [String], environment: [String: String])? {
        guard bytes.count > 4 else { return nil }
        let count = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        guard count > 0, count < 4_096 else { return nil }
        var index = 4
        // Reads one zero-terminated string and steps over its terminator.
        func next() -> String? {
            guard index < bytes.count else { return nil }
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(bytes: bytes[start..<index], encoding: .utf8)
        }
        _ = next()
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        for _ in 0..<count {
            guard let word = next() else { return nil }
            arguments.append(word)
        }
        var environment: [String: String] = [:]
        while let entry = next(), !entry.isEmpty {
            guard let equals = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[..<equals])
            if keys.contains(key) { environment[key] = String(entry[entry.index(after: equals)...]) }
        }
        return (arguments, environment)
    }

    /// The session a Claude command line resumes: the word after `--resume` (or the value of
    /// `--resume=`), when the program's name is `claude`; nil for any other command line.
    public static func resumedSession(arguments: [String]) -> String? {
        guard let program = arguments.first, (program as NSString).lastPathComponent == "claude" else { return nil }
        for (index, word) in arguments.enumerated().dropFirst() {
            if word == "--resume", index + 1 < arguments.count { return arguments[index + 1] }
            if word.hasPrefix("--resume=") { return String(word.dropFirst("--resume=".count)) }
        }
        return nil
    }

    /// The session a Claude command line runs: the word after `--resume` or `--session-id`
    /// (or their `=` forms), when the program's name is `claude`; nil otherwise. A first
    /// launch names its session with `--session-id` (6 Dec 2026: LEAD-2, started as
    /// `claude --session-id <id>` with no hooks, was invisible to the rotation).
    public static func launchedSession(arguments: [String]) -> String? {
        if let resumed = resumedSession(arguments: arguments) { return resumed }
        guard let program = arguments.first, (program as NSString).lastPathComponent == "claude" else { return nil }
        for (index, word) in arguments.enumerated().dropFirst() {
            if word == "--session-id", index + 1 < arguments.count { return arguments[index + 1] }
            if word.hasPrefix("--session-id=") { return String(word.dropFirst("--session-id=".count)) }
        }
        return nil
    }

    /// Every live Claude process that runs a session (resumed or first launch), by session
    /// id; of two for one session, the one started last. The three inputs are injected so
    /// tests need no process.
    public static func liveClaudeProcesses(
        pids: [Int32],
        read: (Int32) -> (arguments: [String], environment: [String: String])?,
        startSeconds: (Int32) -> Int64?
    ) -> [String: ClaudeLiveProcess] {
        var found: [String: ClaudeLiveProcess] = [:]
        for pid in pids {
            guard let process = read(pid), let session = launchedSession(arguments: process.arguments)?.lowercased(), let started = startSeconds(pid) else { continue }
            if let other = found[session], other.startSeconds >= started { continue }
            found[session] = ClaudeLiveProcess(pid: pid, startSeconds: started, environment: process.environment, arguments: process.arguments)
        }
        return found
    }

    /// The same, read from the kernel: every pid of the process table, each one's argument
    /// block. A process of another user, or one that ended meanwhile, is skipped.
    public static func liveClaudeProcesses() -> [String: ClaudeLiveProcess] {
        let estimate = Int(proc_listallpids(nil, 0))
        guard estimate > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: estimate + 64)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard got > 0 else { return [:] }
        return liveClaudeProcesses(pids: pids.prefix(got).filter { $0 > 0 }, read: { readArguments(of: $0, keeping: keptVariables) }, startSeconds: startSeconds(of:))
    }

    /// One process's arguments and the variables named in `keys`, from the kernel; nil for a
    /// process of another user or one that ended.
    public static func readArguments(of pid: Int32, keeping keys: Set<String>) -> (arguments: [String], environment: [String: String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(processArguments: Array(buffer.prefix(size)), keeping: keys)
    }

    /// Every live process whose variable `key` equals `value` (case-insensitive), with the
    /// variables named in `keys`. Used to find where a pane is now from its stable id: its
    /// shell carries the pane's variables even before Claude starts in it.
    public static func processes(where key: String, equals value: String, keeping keys: Set<String>) -> [(pid: Int32, environment: [String: String])] {
        let estimate = Int(proc_listallpids(nil, 0))
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: estimate + 64)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard got > 0 else { return [] }
        return pids.prefix(got).filter { $0 > 0 }.compactMap { pid in
            guard let found = readArguments(of: pid, keeping: keys.union([key])),
                  found.environment[key]?.caseInsensitiveCompare(value) == .orderedSame else { return nil }
            return (pid: pid, environment: found.environment)
        }
    }
}

/// Adoption of Claude sessions that run in a Vmux pane without Vmux's hooks (6 Dec 2026, 14:31Z:
/// LEAD-2 was started as `~/.local/bin/claude --session-id <id> --model claude-fable-5-2`
/// with no `--settings`, so no hook ever recorded it; at its weekly limit the rotation saw
/// nothing and the seat sat stopped). The watcher registers such a process in the hook store,
/// after which it is moved, parked and woken like any session. Pure, except ``transcript``.
public enum ClaudeAccountAdoption {
    /// The live processes in a Vmux pane (surface and workspace variables set) whose session
    /// no hook record tracks, sorted by session id. `tracked` holds lowercased session ids.
    public static func unmanaged(_ live: [String: ClaudeLiveProcess], tracked: Set<String>) -> [(session: String, process: ClaudeLiveProcess)] {
        live.filter { session, process in
            !tracked.contains(session.lowercased())
                && !(process.environment[ClaudeAccountProcessIdentity.surfaceVariable] ?? "").isEmpty
                && !(process.environment[ClaudeAccountProcessIdentity.workspaceVariable] ?? "").isEmpty
        }
        .map { (session: $0.key, process: $0.value) }
        .sorted { $0.session < $1.session }
    }

    /// The transcript of `session` under a Claude config folder: the first
    /// `<root>/projects/<folder>/<session>.jsonl` that exists, nil when none. One listing of
    /// the projects folder, O(projects).
    public static func transcript(session: String, configRoot: URL) -> String? {
        let projects = configRoot.appendingPathComponent("projects")
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        return folders.sorted().lazy
            .map { projects.appendingPathComponent($0).appendingPathComponent("\(session).jsonl").path }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The `--model` value of a command line (`--model X`, `--model=X`, `-m X`), nil without one.
    public static func launchModel(arguments: [String]) -> String? {
        for (index, word) in arguments.enumerated().dropFirst() {
            if word == "--model" || word == "-m", index + 1 < arguments.count { return arguments[index + 1] }
            if word.hasPrefix("--model=") { return String(word.dropFirst("--model=".count)) }
        }
        return nil
    }
}
