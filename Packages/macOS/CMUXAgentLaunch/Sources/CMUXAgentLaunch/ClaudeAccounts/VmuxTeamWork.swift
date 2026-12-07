import Darwin
import Foundation

// Live work under a seat's agent (team-tune, 7 Dec 2026). A seat that ended its turn while its
// build, test or background shell still runs is working, not idle: on main 8fecddcf59b such a
// seat was `idle-owes` and its lead woken ~30 s after the turn ended.
//
// The agent of a pane is the foreground process-group leader of the pane's terminal that is no
// shell and carries the pane's `CMUX_SURFACE_ID` (the variable every process of a Vmux pane
// inherits). Its work is the number of shells among its descendants, the top-most only: Claude
// Code and Codex run every tool command, background ones included, in a shell they spawn, and a
// build or test runs under that shell. What never counts: the agent's MCP servers and the app's
// long-lived hook helpers (`cmux hooks claude inbox-wait`, `spool-forwarder`), which are no
// shells (exec'd binaries), and Claude's `caffeinate`. A hook that runs as a shell lasts its hook
// only; the seat reads working for those seconds and its idle time starts after.
// Observed on this Mac, 7 Dec 2026 13:58-14:05Z, a Claude seat (`ps -o pid,ppid,pgid,tpgid,ucomm`):
// the agent `2.1.337` pid = pgid = tpgid on ttys004; children python3.11 (brain MCP), cmux-cua,
// `cmux team mcp`, `cmux hooks claude ...`, caffeinate, sourcekit-lsp, and its tool shells
// `/bin/zsh -c source ~/.claude/shell-snapshots/...` (detached: own pgid, no tty, parent still
// the agent). Codex seats: `codex` pid = pgid = tpgid, children MCP servers and
// codex-code-mode-host. Claude's short name is its version (`2.1.337`), so the agent is found by
// its place (foreground leader), never by its name.
//
// Cost: one KERN_PROC_ALL read a scan (this user's processes, O(processes)), plus one
// KERN_PROCARGS2 read for each agent never seen before (its pane id is cached by pid and start
// time). Memory: the table of one scan, freed after it.

/// One process of the kernel's table, as the work rule needs it.
public struct VmuxTeamProcess: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    /// The foreground process group of its terminal (`e_tpgid`); 0 or less without a terminal.
    public var foregroundGroup: Int32
    /// Its short name (`p_comm`, at most 16 bytes): `zsh`, `codex`, `2.1.337`.
    public var name: String
    /// Start time, epoch microseconds: with `pid`, the process's identity.
    public var started: Int64

    /// A process from explicit values.
    public init(pid: Int32, parent: Int32, foregroundGroup: Int32, name: String, started: Int64 = 0) {
        self.pid = pid
        self.parent = parent
        self.foregroundGroup = foregroundGroup
        self.name = name
        self.started = started
    }
}

/// The work rule (pure) and the kernel reads (impure).
public enum VmuxTeamWork {
    /// Short names of the shells whose top-most instances under an agent count as its work.
    public static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "fish", "tcsh", "csh"]

    /// The agents of a table: foreground group leaders of a terminal that are no shell. Pure,
    /// O(table).
    public static func agents(in table: [VmuxTeamProcess]) -> [VmuxTeamProcess] {
        table.filter { $0.foregroundGroup > 0 && $0.pid == $0.foregroundGroup && !shells.contains($0.name) }
    }

    /// The work of each agent: its top-most descendant shells (a shell's own descendants are part
    /// of its job and are not walked). Pure, O(table) for all agents together, since the
    /// descendant trees of distinct agents never overlap and an agent under an agent is walked
    /// as part of the outer one.
    public static func work(table: [VmuxTeamProcess], agents: [VmuxTeamProcess]) -> [Int32: Int] {
        var children: [Int32: [VmuxTeamProcess]] = [:]
        for process in table where process.pid != process.parent { children[process.parent, default: []].append(process) }
        var result: [Int32: Int] = [:]
        for agent in agents {
            var count = 0
            var stack = children[agent.pid] ?? []
            while let next = stack.popLast() {
                if shells.contains(next.name) {
                    count += 1
                } else {
                    stack += children[next.pid] ?? []
                }
            }
            result[agent.pid] = count
        }
        return result
    }

    /// This user's processes from the kernel (one `KERN_PROC_ALL` read); empty when it fails.
    public static func table() -> [VmuxTeamProcess] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // The table can grow between the two calls.
        size += 64 * MemoryLayout<kinfo_proc>.stride
        var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 3, &entries, &size, nil, 0) == 0 else { return [] }
        let user = getuid()
        return entries.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { entry in
            guard entry.kp_proc.p_pid > 0, entry.kp_eproc.e_ucred.cr_uid == user else { return nil }
            let name = withUnsafeBytes(of: entry.kp_proc.p_comm) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
            let start = entry.kp_proc.p_starttime
            return VmuxTeamProcess(pid: entry.kp_proc.p_pid, parent: entry.kp_eproc.e_ppid, foregroundGroup: entry.kp_eproc.e_tpgid, name: name,
                                   started: Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec))
        }
    }
}

/// The work of every Vmux pane's agent, scanned from the kernel. Not thread-safe: one owner
/// (the app's team notifier queue) calls ``scan()``.
public final class VmuxTeamWorkScanner {
    /// A process's identity: a pid is reused, a pid and start time are not.
    private struct Identity: Hashable {
        var pid: Int32
        var started: Int64
    }

    /// Each agent's pane id (upper case; nil when it carries none), by identity.
    private var panes: [Identity: String?] = [:]

    /// A scanner with an empty cache.
    public init() {}

    /// Live work processes by pane runtime id (upper case): every pane whose agent was found,
    /// 0 included. O(processes) plus one argument read per new agent.
    public func scan() -> [String: Int] {
        let table = VmuxTeamWork.table()
        let agents = VmuxTeamWork.agents(in: table)
        let work = VmuxTeamWork.work(table: table, agents: agents)
        var seen: [Identity: String?] = [:]
        var result: [String: Int] = [:]
        for agent in agents {
            let key = Identity(pid: agent.pid, started: agent.started)
            let pane: String? = panes[key] ?? ClaudeAccountProcessIdentity.readArguments(of: agent.pid, keeping: [ClaudeAccountProcessIdentity.surfaceVariable])?
                .environment[ClaudeAccountProcessIdentity.surfaceVariable]?.uppercased()
            // updateValue keeps a nil pane cached (a subscript set of nil would drop the key).
            seen.updateValue(pane, forKey: key)
            guard let pane else { continue }
            result[pane] = max(result[pane] ?? 0, work[agent.pid] ?? 0)
        }
        // Agents that ended leave the cache: it holds the live ones only.
        panes = seen
        return result
    }
}
