import Darwin
import Foundation

// Vmux install A2 (18 Nov 2026): a message sent to an agent pane is reported sent only when the
// agent itself took it. This file holds the parts that need no socket: reading the app's submit events,
// judging the prompt length, when Enter may be pressed again, and which panes run an agent.

// MARK: - Submit events

/// One `agent.hook.UserPromptSubmit` event of the app's event stream: the agent's own word that it
/// took a prompt (plan point 1). Claude and Codex both report it 0.05 to 3 s after Enter, idle or
/// busy, with the pane and the prompt's length (challenge F3; 0.6 s measured on 18 Nov at 11:52).
public struct SubmitEvent: Equatable, Sendable {
    /// The event's sequence number on the app's bus; only events after the send's start count.
    public let sequence: Int64
    /// The pane the prompt was typed in, upper-cased.
    public let surfaceID: String
    /// `claude` or `codex` (the event's `_source`), when given.
    public let source: String?
    /// The submitted prompt's length in graphemes, when the hook could measure it.
    public let promptLength: Int?

    /// Creates an event from explicit values (tests and the fake app).
    public init(sequence: Int64, surfaceID: String, source: String?, promptLength: Int?) {
        self.sequence = sequence
        self.surfaceID = surfaceID.uppercased()
        self.source = source
        self.promptLength = promptLength
    }

    /// The stream's event name for a submitted prompt.
    public static let eventName = "agent.hook.UserPromptSubmit"

    /// Reads one decoded `events.stream` frame; nil for an ack, a heartbeat, another event name, or
    /// a frame without a sequence number or pane.
    public init?(frame: [String: Any]) {
        guard frame["type"] as? String == "event", frame["name"] as? String == Self.eventName,
              let sequence = (frame["seq"] as? NSNumber)?.int64Value else { return nil }
        let payload = frame["payload"] as? [String: Any] ?? [:]
        guard let surface = (frame["surface_id"] as? String) ?? (payload["surface_id"] as? String), !surface.isEmpty else { return nil }
        let length = (payload["prompt_length"] as? NSNumber)?.intValue
        self.init(sequence: sequence, surfaceID: surface, source: (payload["_source"] as? String) ?? (frame["source"] as? String), promptLength: length)
    }
}

// MARK: - Length judgement

/// What a submitted prompt's length says about the text that was sent (plan point 1).
public enum SubmitLengthVerdict: Equatable, Sendable {
    /// Same length: the text went in alone.
    case exact
    /// Longer: the text went in with other text, such as a draft that was already there.
    case merged(extra: Int)
    /// Shorter: part of the text did not reach the agent.
    case lost(missing: Int)
    /// The event carried no length.
    case unmeasured
}

/// Judges a submit event's prompt length against the sent text.
public enum SubmitProof {
    /// The length an agent reports for `text`. The unit is graphemes (Swift `String.count`),
    /// measured on 18 Nov 2026 (gate 2): a text of 70 graphemes, 75 scalars, 79 UTF-16 units and
    /// 99 UTF-8 bytes was reported as 70 by Claude and by Codex, and Claude's NFC rewrite of
    /// "e + combining accent" kept that count. Not counted, so that an agent that drops them is
    /// not taken for a loss: white space at either end, tabs (typed as a Tab key), and trailing
    /// backslashes (Claude takes one as a line continuation, install A, 16 Nov).
    public static func expectedLength(of text: String) -> Int {
        var body = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while body.last == "\\" { body = body.dropLast() }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.reduce(0) { $1 == "\t" ? $0 : $0 + 1 }
    }

    /// Compares the event's `promptLength` with what `sent` should give.
    public static func judge(sent: String, promptLength: Int?) -> SubmitLengthVerdict {
        guard let promptLength else { return .unmeasured }
        let expected = expectedLength(of: sent)
        if promptLength == expected { return .exact }
        return promptLength > expected ? .merged(extra: promptLength - expected) : .lost(missing: expected - promptLength)
    }
}

// MARK: - Pressing Enter again

/// One read of a pane's input box (`surface.input_state`).
public struct SubmitBoxReading: Equatable, Sendable {
    /// `empty`, `draft`, `dialog` or `unknown`; nil when the app did not answer.
    public var state: String?
    /// The draft's length as drawn on screen.
    public var draftLength: Int?
    /// The app's lifecycle says the agent waits on a person (a question or a permission).
    public var waitingOnHuman: Bool
    /// The app's own agent flag (from hooks).
    public var agent: Bool

    /// Creates a reading from explicit values.
    public init(state: String?, draftLength: Int? = nil, waitingOnHuman: Bool = false, agent: Bool = false) {
        self.state = state
        self.draftLength = draftLength
        self.waitingOnHuman = waitingOnHuman
        self.agent = agent
    }

    /// Reads a `surface.input_state` result.
    public init(result: [String: Any]?) {
        self.init(
            state: result?["state"] as? String,
            draftLength: (result?["draft_length"] as? NSNumber)?.intValue,
            waitingOnHuman: (result?["waiting_on_human"] as? Bool) == true,
            agent: (result?["agent"] as? Bool) == true
        )
    }
}

/// When the send may press Enter again while no submit event has come (plan point 2).
public enum SubmitPressPolicy {
    /// Gate 1, measured live on 18 Nov 2026: a spare Enter on an empty Claude prompt (fresh, with
    /// its grey suggestion, and after a reply) and on an empty Codex prompt submitted nothing. So
    /// a press on an `unknown` box, where the text may sit out of sight, costs nothing when the
    /// text already went.
    public static let spareEnterIsHarmless = true

    /// Whether to press Enter now, and why not when the answer is no.
    /// - Parameters:
    ///   - box: The box now.
    ///   - previousDraftLength: The drawn draft length at the previous read, when it was a draft.
    ///     A draft is pressed only when its length did not change (someone typing changes it).
    ///   - screen: The pane's screen as plain text, when it could be read.
    ///   - textHead: ``head(of:)`` of the sent text.
    ///   - textSeen: The head was seen in the prompt row at some read since the typing.
    public static func decide(box: SubmitBoxReading, previousDraftLength: Int?, screen: String?, textHead: String, textSeen: Bool) -> (press: Bool, reason: String) {
        if box.waitingOnHuman { return (false, "the pane waits on a person") }
        let state = box.state ?? "unknown"
        if state == "dialog" { return (false, "a dialog is open") }
        if let screen, showsSelectionMenu(screen) { return (false, "a menu is on screen") }
        switch state {
        case "draft":
            guard let screen, promptRowHolds(head: textHead, screen: screen) else {
                return (false, "the draft on screen is not the sent text")
            }
            guard let previousDraftLength, previousDraftLength == box.draftLength else {
                return (false, "the draft is still changing")
            }
            return (true, "the sent text is still in the prompt")
        case "unknown":
            if spareEnterIsHarmless || textSeen { return (true, "the prompt is out of sight") }
            return (false, "the prompt is out of sight and the text was never seen typed")
        default:
            return (false, "the box is empty")
        }
    }

    /// The first graphemes of `text` with white space collapsed: what the prompt row must show
    /// for the draft to be the sent text. Twelve graphemes fit the first row of any agent pane.
    public static func head(of text: String) -> String {
        String(collapsed(text).prefix(12))
    }

    /// Whether the lower part of the screen shows a numbered choice under a selection glyph, such
    /// as Codex's `› 1. Update now` (an Enter runs a curl install; the app reads it as a draft,
    /// seen on 18 Nov at 11:53) or Claude's `❯ 1. Yes, switch to Opus 5.5` (read as `unknown`).
    public static func showsSelectionMenu(_ screen: String) -> Bool {
        let rows = screen.components(separatedBy: "\n").suffix(14)
        return rows.contains { row in
            guard let rest = afterPromptGlyph(row) else { return false }
            let digits = rest.prefix { $0.isNumber }
            return !digits.isEmpty && rest.dropFirst(digits.count).hasPrefix(".")
        }
    }

    /// Whether the last prompt row of the screen, with its continuation rows, holds `head`.
    public static func promptRowHolds(head: String, screen: String) -> Bool {
        guard !head.isEmpty else { return false }
        let rows = screen.components(separatedBy: "\n")
        guard let start = rows.lastIndex(where: { afterPromptGlyph($0) != nil }) else { return false }
        var text = afterPromptGlyph(rows[start]).map(String.init) ?? ""
        for row in rows[(start + 1)...] {
            let plain = row.trimmingCharacters(in: .whitespaces)
            if plain.isEmpty || plain.unicodeScalars.allSatisfy({ (0x2500...0x257F).contains($0.value) }) { break }
            text += " " + plain
        }
        return collapsed(text).hasPrefix(head)
    }

    /// The row's text after a `❯` or `›` prompt glyph (an optional `│` border and spaces
    /// before it, spaces or a no-break space after it); nil for a row with no glyph.
    static func afterPromptGlyph(_ row: String) -> Substring? {
        var body = Substring(row.replacingOccurrences(of: "\u{00A0}", with: " ")).drop { $0 == " " }
        if body.first == "\u{2502}" { body = body.dropFirst().drop { $0 == " " } }
        guard body.first == "\u{276F}" || body.first == "\u{203A}" else { return nil }
        return body.dropFirst().drop { $0 == " " }
    }

    /// `text` with every run of white space turned into one space and no space at the ends.
    static func collapsed(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

// MARK: - Which panes run an agent

/// The agent a pane runs.
public enum PaneAgentKind: String, Equatable, Sendable {
    case claude
    case codex
    /// Antigravity's CLI: its launcher `agy` execs the real binary, named `antigravity` (unit 8).
    case agy
}

/// What the process table says about a pane's terminal (plan point 4).
public enum PaneForeground: Equatable, Sendable {
    /// A Claude, Codex or agy process is in the terminal's foreground group.
    case agent(PaneAgentKind)
    /// A program that carries the agent beyond this Mac or into a terminal of its own (ssh,
    /// tmux, screen, ...): only the app and the screen can tell.
    case transport(String)
    /// Another program holds the foreground: a shell, an editor.
    case other(String)
    /// No local process carries the pane's id.
    case notFound
}

/// The plan's rule for an agent pane, which decides the proof, the extra Enter and the refusal
/// to type over a draft (plan point 4, challenge F2): a pane with a `claude` or `codex` process
/// in the foreground of its terminal, or, when no local process can tell, one the app knows as an
/// agent pane or one with an agent input row on screen.
public enum AgentPaneRule {
    /// The verdict: an agent pane or not, its kind when the process table names it, and why.
    public struct Verdict: Equatable, Sendable {
        public let isAgent: Bool
        public let kind: PaneAgentKind?
        public let reason: String
    }

    /// Classifies one pane.
    /// - Parameters:
    ///   - foreground: The process table's word (``ForegroundAgentScan``).
    ///   - appAgent: `surface.input_state`'s `agent` (set by the agent's hooks; false for a live
    ///     Codex until its first prompt, seen on 18 Nov at 11:53).
    ///   - screenState: `surface.input_state`'s `state`.
    public static func classify(foreground: PaneForeground, appAgent: Bool, screenState: String?) -> Verdict {
        switch foreground {
        case .agent(let kind):
            return Verdict(isAgent: true, kind: kind, reason: "\(kind.rawValue) runs in the foreground")
        case .other(let name):
            // A local program other than an agent holds the terminal: what is typed goes to it,
            // whatever the app's flag (a stale flag after the agent quit) or the screen says.
            return Verdict(isAgent: false, kind: nil, reason: "\(name) runs in the foreground")
        case .transport, .notFound:
            if appAgent { return Verdict(isAgent: true, kind: nil, reason: "the app knows an agent there") }
            if screenState == "empty" || screenState == "draft" {
                return Verdict(isAgent: true, kind: nil, reason: "an agent input row is on screen")
            }
            return Verdict(isAgent: false, kind: nil, reason: "no agent seen")
        }
    }
}

/// Reads, from the kernel, which program holds the foreground of each Vmux pane's terminal.
///
/// A pane is found by its id in the environment of the processes on its terminal
/// (`CMUX_SURFACE_ID`, which Vmux gives every process it starts in a pane, respawned panes
/// included), not by the terminal name the app reports: on 18 Nov that name was missing for a
/// respawned pane and the same terminal was named for two panes.
public enum ForegroundAgentScan {
    /// One process of the table, with only what the scan needs.
    public struct Process: Equatable, Sendable {
        public let pid: Int32
        public let processGroup: Int32
        /// The foreground process group of the process's terminal.
        public let terminalGroup: Int32
        /// The terminal device; processes without one are not listed.
        public let terminal: Int32
        /// `argv`, empty when the kernel refused it (another user's process).
        public let arguments: [String]
        /// The short command name, used when the arguments are not readable.
        public let command: String
        /// The process's `CMUX_SURFACE_ID`, upper-cased.
        public let surfaceID: String?

        /// Creates a process from explicit values (tests).
        public init(pid: Int32, processGroup: Int32, terminalGroup: Int32, terminal: Int32, arguments: [String], command: String, surfaceID: String?) {
            self.pid = pid
            self.processGroup = processGroup
            self.terminalGroup = terminalGroup
            self.terminal = terminal
            self.arguments = arguments
            self.command = command
            self.surfaceID = surfaceID?.uppercased()
        }
    }

    /// Programs that carry what is typed to an agent this scan cannot see.
    static let transports: Set<String> = ["ssh", "mosh", "mosh-client", "autossh", "et", "tmux", "screen", "zellij", "docker", "kubectl", "lima", "limactl"]

    /// Whether a command line is Claude Code, Codex or agy: the program named `claude`, `codex`,
    /// `agy` or `antigravity` (agy's real binary, which its launcher execs), or a Claude version
    /// binary, or a Node script of the Claude or Codex package.
    public static func agentKind(arguments: [String]) -> PaneAgentKind? {
        for word in arguments.prefix(2) {
            let name = (word as NSString).lastPathComponent
            if name == "claude" || word.contains("/claude/versions/") || word.contains("@anthropic-ai/claude-code") { return .claude }
            if name == "codex" || word.contains("@openai/codex") { return .codex }
            if name == "antigravity" || name == "agy" { return .agy }
        }
        return nil
    }

    /// The foreground of each pane, by upper-cased pane id. Pure.
    /// - Each terminal belongs to the pane id most of its processes carry; its foreground is
    ///   the group the terminal names.
    /// - macOS hides the environment of system binaries such as `/bin/zsh` (seen on 18 Nov: no
    ///   variable readable for a test shell), so a pane that runs only a shell carries no
    ///   readable id. For such a pane, `appTerminals` (the terminal device the app reports for
    ///   it) is used, unless the processes of that terminal name another pane: the app's
    ///   terminal names can be stale (on 18 Nov one was given for two panes).
    public static func foregrounds(of processes: [Process], appTerminals: [String: Int32] = [:]) -> [String: PaneForeground] {
        var result: [String: PaneForeground] = [:]
        var owners: [Int32: String] = [:]
        let terminals = Dictionary(grouping: processes, by: \.terminal)
        for (terminal, members) in terminals {
            var votes: [String: Int] = [:]
            for process in members { if let id = process.surfaceID { votes[id, default: 0] += 1 } }
            guard let owner = votes.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { continue }
            owners[terminal] = owner
            guard let verdict = foreground(of: members) else { continue }
            // A terminal of a moved or stale pane may name the same id: an agent wins.
            if case .agent = result[owner] { continue }
            result[owner] = verdict
        }
        for (surface, terminal) in appTerminals {
            let pane = surface.uppercased()
            guard result[pane] == nil, owners[terminal] == nil || owners[terminal] == pane,
                  let members = terminals[terminal], let verdict = foreground(of: members) else { continue }
            result[pane] = verdict
        }
        return result
    }

    /// What holds the foreground of one terminal, from its processes; nil when the foreground
    /// group is not among them (it ended between two reads).
    static func foreground(of members: [Process]) -> PaneForeground? {
        let front = members.filter { $0.processGroup == $0.terminalGroup }
        if let kind = front.lazy.compactMap({ agentKind(arguments: $0.arguments) }).first { return .agent(kind) }
        guard let leader = front.first(where: { $0.pid == $0.processGroup }) ?? front.first else { return nil }
        let name = leader.arguments.first.map { ($0 as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-")) } ?? ""
        let shown = name.isEmpty ? leader.command : name
        return transports.contains(shown) ? .transport(shown) : .other(shown)
    }

    /// The same, read from the kernel: every process of this user that has a terminal, each with
    /// its argument block and `CMUX_SURFACE_ID` only (the rest of the environment holds secrets
    /// and is never kept). About 300 reads, a few milliseconds.
    /// - Parameter appTerminals: The terminal name the app reports per pane (`ttys017`), from
    ///   `system.tree`.
    public static func snapshot(appTerminals: [String: String] = [:]) -> [String: PaneForeground] {
        foregrounds(of: terminalProcesses(), appTerminals: appTerminals.compactMapValues(terminalDevice(named:)))
    }

    /// The device number of a terminal named like `ttys017`; nil when there is no such device.
    public static func terminalDevice(named name: String) -> Int32? {
        var info = stat()
        guard !name.isEmpty, !name.contains("/"), stat("/dev/" + name, &info) == 0 else { return nil }
        return Int32(bitPattern: UInt32(truncatingIfNeeded: info.st_rdev))
    }

    /// The kernel's process table, reduced to this user's processes with a terminal.
    static func terminalProcesses() -> [Process] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // The table can grow between the two calls.
        size += 64 * MemoryLayout<kinfo_proc>.stride
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 3, &table, &size, nil, 0) == 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride
        let user = getuid()
        let noTerminal = Int32(bitPattern: UInt32.max)
        var processes: [Process] = []
        for entry in table.prefix(count) {
            let terminal = entry.kp_eproc.e_tdev
            guard terminal != noTerminal, terminal != 0, entry.kp_eproc.e_ucred.cr_uid == user else { continue }
            let pid = entry.kp_proc.p_pid
            let read = ClaudeAccountProcessIdentity.readArguments(of: pid, keeping: [ClaudeAccountProcessIdentity.surfaceVariable])
            let command = withUnsafeBytes(of: entry.kp_proc.p_comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            processes.append(Process(
                pid: pid,
                processGroup: entry.kp_eproc.e_pgid,
                terminalGroup: entry.kp_eproc.e_tpgid,
                terminal: terminal,
                arguments: read?.arguments ?? [],
                command: command,
                surfaceID: read?.environment[ClaudeAccountProcessIdentity.surfaceVariable]
            ))
        }
        return processes
    }
}
