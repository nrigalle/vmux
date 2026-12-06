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
