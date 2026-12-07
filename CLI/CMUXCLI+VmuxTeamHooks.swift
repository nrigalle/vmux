import CMUXAgentLaunch
import Darwin
import Foundation

// MARK: - `cmux team hook context|prompt|keep` (DESIGN.md §1 wrapper hooks, §4 unit 4; A1)
// The direct entries of Claude's settings (CMUXCLI+ClaudeHookSettings.swift, and the wrapper's
// byte-for-byte copy): SessionStart `context`, UserPromptSubmit `prompt`, PreCompact `keep`.
// The answers are VmuxTeamHook's (CMUXAgentLaunch, tested there); this file only reads the
// hook's stdin and prints. Files only, no app socket: a pane in no team answers after one
// failed open of its `by-pane` record.

extension CMUXCLI {
    /// A team hook entry: prints its answer and never fails its caller (`{}` on any fault, and
    /// nothing for `keep`, whose stdout Claude adds to the compaction instructions). Only
    /// `context` reads stdin (it needs Claude's `source`).
    func runVmuxTeamHook(words: [String], args: [String]) {
        let verb = words.first ?? ""
        let input = verb == "context" ? Self.vmuxTeamHookInput() : Data()
        let answer = VmuxTeamHook.respond(verb: verb, input: input, environment: ProcessInfo.processInfo.environment)
        if !answer.isEmpty { print(answer) }
        fflush(stdout)
    }

    /// `cmux hooks codex|antigravity team-context` (unit 8): Codex's SessionStart companion and
    /// agy's SessionStart hook. The same answer as `team hook context`, in the agent's own hook
    /// form (``VmuxTeamKind/hookAnswer(_:kind:)``): `{}` for a pane in no team or on any fault.
    /// False for any other subcommand. Files only, no app socket.
    func runVmuxTeamAgentHookIfMatched(agent: String, commandArgs: [String]) -> Bool {
        guard commandArgs.first == "team-context" else { return false }
        let kind = agent == "antigravity" ? "agy" : agent
        let answer = VmuxTeamHook.respond(verb: "context", input: Self.vmuxTeamHookInput(), environment: ProcessInfo.processInfo.environment)
        print(VmuxTeamKind.hookAnswer(answer, kind: kind))
        fflush(stdout)
        return true
    }

    /// The lead's plan line (A1) for a prompt of a Codex or agy pane, nil for any other pane:
    /// Codex's inbox-drain and agy's first PreInvocation add it to the orders they hand over.
    static func vmuxTeamLeadPlanLine() -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(VmuxTeamHook.respond(verb: "prompt", input: Data(), environment: ProcessInfo.processInfo.environment).utf8)) as? [String: Any],
              let output = object["hookSpecificOutput"] as? [String: Any], let line = output["additionalContext"] as? String, !line.isEmpty else { return nil }
        return line
    }

    /// The hook's stdin (Claude's JSON), at most 1 MiB; nothing from a terminal or on error.
    static func vmuxTeamHookInput() -> Data {
        guard isatty(STDIN_FILENO) == 0 else { return Data() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count < 1 << 20 {
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }
}
