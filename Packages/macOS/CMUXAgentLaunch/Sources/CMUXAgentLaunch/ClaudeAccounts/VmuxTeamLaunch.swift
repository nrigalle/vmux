import Foundation

// Team commands (6 Dec 2026): the start command `cmux team open` gives a new pane through
// `surface.respawn`, so nothing is typed into a shell that may still be starting. Built like
// the account move's (`ClaudeAccountMoveCommand.startCommand`): the person's login shell runs a
// POSIX `/bin/sh -c` text, so any shell works. Claude starts through the pane's wrapper shim
// `$CMUX_CLAUDE_WRAPPER_SHIM`, never an absolute `claude` path and never with `--session-id`:
// only then does the account rotation register the session (the wrapper makes the id). The
// chosen account is preset (`VMUX_CLAUDE_ACCOUNT`, slot folder); the wrapper keeps it while it
// is eligible (`launch-keep`).

/// The launch text of a new team seat.
public enum VmuxTeamLaunch {
    /// The first message of a seat: its brief, the team's rules file when there is one, and
    /// its mailbox.
    public static func prompt(seat: String, brief: String, rules: String?, mailbox: String) -> String {
        let read = rules.map { "\(brief) and \($0)" } ?? brief
        return "You are the seat \(seat) of the team. Read \(read), then follow the brief. Orders and questions for your seat are in \(mailbox)."
    }

    /// The POSIX text run in the new pane's login shell: go to the seat's working folder
    /// (`workdir`, else the team folder), select the account, name the seat, put the team's
    /// `scripts/team-bin` first on PATH when it exists, then replace the shell with the wrapper
    /// shim. A pane without the shim fails at once. `idleGate` exports `CMUX_TEAM_IDLE_GATE=1`
    /// (the team opted in): only then do the wrapper and `inject-settings` add the idle gate's
    /// Stop hook to the seat. A store team's folder holds only team files, so its seats work in
    /// the opener's folder instead.
    public static func innerCommand(folder: String, seat: String, model: String, prompt: String, account: ClaudeAccount?, teamBin: String?, idleGate: Bool = false, workdir: String? = nil) -> String {
        let quote = ClaudeAccountStore.shellQuote
        var text = "cd \(quote(workdir ?? folder)) || exit 1; "
        if let account { text += ClaudeAccountStore.shellSelection(of: account) }
        // The seat's team folder reaches its hooks (`cmux team idle-gate`) and its own commands.
        text += "export TEAM_SEAT=\(quote(seat)) VMUX_TEAM_FOLDER=\(quote(folder)); "
        if idleGate { text += "export CMUX_TEAM_IDLE_GATE=1; " }
        if let teamBin { text += "export PATH=\(quote(teamBin))\":$PATH\"; " }
        text += #"exec "${CMUX_CLAUDE_WRAPPER_SHIM:?no wrapper shim in this pane}" --model "#
        return text + quote(model) + " --dangerously-skip-permissions " + quote(prompt)
    }

    /// The full `surface.respawn` command: the login shell (`$SHELL -l -i -c`) running
    /// ``innerCommand(folder:seat:model:prompt:account:teamBin:)`` under `/bin/sh -c`.
    public static func startCommand(folder: String, seat: String, model: String, prompt: String, account: ClaudeAccount?, teamBin: String?, idleGate: Bool = false, workdir: String? = nil) -> String {
        launch(innerCommand(folder: folder, seat: seat, model: model, prompt: prompt, account: account, teamBin: teamBin, idleGate: idleGate, workdir: workdir))
    }

    /// Wraps a POSIX inner command for `surface.respawn`: the login shell (`$SHELL -l -i -c`)
    /// runs it under `/bin/sh -c`, so any login shell works.
    static func launch(_ innerCommand: String) -> String {
        let quote = ClaudeAccountStore.shellQuote
        let inner = "/bin/sh -c " + quote(innerCommand)
        let launcher = #"exec "${SHELL:-/bin/zsh}" -l -i -c "$1""#
        return "/bin/sh -c " + quote(launcher) + " vmux-team-open " + quote(inner)
    }

    // MARK: Antigravity (agy) seats

    /// The POSIX text that starts an agy seat, like ``innerCommand(folder:seat:model:prompt:account:teamBin:idleGate:)``
    /// but through the pane's agy shim `$CMUX_AGY_WRAPPER_SHIM` (Vmux's agy wrapper installs its
    /// status hooks and records the launch) and with no Claude account. `agyPath`, when given, is
    /// the real agy, passed to the wrapper as `CMUX_CUSTOM_ANTIGRAVITY_PATH`. The team folder is
    /// trusted for this session only (`--settings`, never saved), so agy's trust dialog does not
    /// stop the launch; the brief is the first prompt (`-i`, agy stays interactive). `workdir`,
    /// as for a Claude seat (`--cwd`, or a store team's default), is where agy runs; it is
    /// trusted too, since agy asks about the folder it runs in.
    /// `model` nil: agy's own default model (`team open --kind agy` with no `--model`).
    public static func agyInnerCommand(folder: String, seat: String, model: String?, prompt: String, agyPath: String?, teamBin: String?, workdir: String? = nil) -> String {
        let quote = ClaudeAccountStore.shellQuote
        var text = "cd \(quote(workdir ?? folder)) || exit 1; "
        text += "export TEAM_SEAT=\(quote(seat)) VMUX_TEAM_FOLDER=\(quote(folder)); "
        if let agyPath { text += "export CMUX_CUSTOM_ANTIGRAVITY_PATH=\(quote(agyPath)); " }
        if let teamBin { text += "export PATH=\(quote(teamBin))\":$PATH\"; " }
        text += #"exec "${CMUX_AGY_WRAPPER_SHIM:?no agy wrapper shim in this pane}""#
        if let model { text += " --model " + quote(model) }
        let trust = agyTrust(folders: [workdir ?? folder, folder])
        return text + " --dangerously-skip-permissions --settings " + quote(trust) + " -i " + quote(prompt)
    }

    /// The full `surface.respawn` command of an agy seat (see ``agyInnerCommand(folder:seat:model:prompt:agyPath:teamBin:workdir:)``).
    public static func agyStartCommand(folder: String, seat: String, model: String?, prompt: String, agyPath: String?, teamBin: String?, workdir: String? = nil) -> String {
        launch(agyInnerCommand(folder: folder, seat: seat, model: model, prompt: prompt, agyPath: agyPath, teamBin: teamBin, workdir: workdir))
    }

    // MARK: Codex seats (team unit 8)

    /// The POSIX text that starts a Codex seat: like an agy seat, through the pane's Codex shim
    /// `$CMUX_CODEX_WRAPPER_SHIM` (Vmux's Codex wrapper injects its hooks, the team MCP server
    /// and records the launch), with no Claude account. No sandbox and no approval prompts
    /// (`--dangerously-bypass-approvals-and-sandbox`, the owner's rule for his agents). Session
    /// only, nothing saved: the work folder and the team folder are trusted (`projects.<dir>.
    /// trust_level`), so Codex's trust screen does not stop the launch, and the update check is
    /// off (its "Update now" menu took an Enter as an install in a live check, 7 Dec 2026). The
    /// brief is Codex's first prompt. `model` nil keeps the person's Codex default.
    public static func codexInnerCommand(folder: String, seat: String, model: String?, prompt: String, teamBin: String?, workdir: String? = nil) -> String {
        let quote = ClaudeAccountStore.shellQuote
        var text = "cd \(quote(workdir ?? folder)) || exit 1; "
        text += "export TEAM_SEAT=\(quote(seat)) VMUX_TEAM_FOLDER=\(quote(folder)); "
        if let teamBin { text += "export PATH=\(quote(teamBin))\":$PATH\"; " }
        text += #"exec "${CMUX_CODEX_WRAPPER_SHIM:?no codex wrapper shim in this pane}""#
        if let model { text += " --model " + quote(model) }
        text += " --dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false"
        for directory in unique([workdir ?? folder, folder]) {
            text += " -c " + quote(codexTrust(directory))
        }
        return text + " " + quote(prompt)
    }

    /// The full `surface.respawn` command of a Codex seat (see ``codexInnerCommand(folder:seat:model:prompt:teamBin:workdir:)``).
    public static func codexStartCommand(folder: String, seat: String, model: String?, prompt: String, teamBin: String?, workdir: String? = nil) -> String {
        launch(codexInnerCommand(folder: folder, seat: seat, model: model, prompt: prompt, teamBin: teamBin, workdir: workdir))
    }

    /// One Codex `-c` override that trusts a folder for this session: `projects."<dir>".trust_level="trusted"`,
    /// the folder as a TOML basic string (backslash and quote escaped).
    static func codexTrust(_ directory: String) -> String {
        let key = directory.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "projects.\"\(key)\".trust_level=\"trusted\""
    }

    /// The folders in order, each once.
    static func unique(_ folders: [String]) -> [String] {
        var seen: [String] = []
        for folder in folders where !seen.contains(folder) { seen.append(folder) }
        return seen
    }

    /// agy's session-only settings that trust the given folders, each once in order:
    /// `{"trustedWorkspaces":["<workdir>","<team folder>"]}`, one entry when they are the same.
    static func agyTrust(folders: [String]) -> String {
        var unique: [String] = []
        for folder in folders where !unique.contains(folder) { unique.append(folder) }
        let data = (try? JSONSerialization.data(withJSONObject: ["trustedWorkspaces": unique], options: [.withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// agy's prompt history under a home folder: one JSON line per prompt agy accepted.
    public static func agyHistoryPath(home: String) -> String {
        home + "/.gemini/antigravity-cli/history.jsonl"
    }

    /// Whether agy's prompt history lines hold `prompt` as accepted at or after `since` (epoch
    /// seconds). agy 1.5.24 appends `{"display": <prompt>, "timestamp": <ms>, "workspace":
    /// <folder>}` per prompt; only the exact prompt counts and other lines are skipped. O(lines).
    public static func agyHistoryHolds(prompt: String, since: Double, lines: [String]) -> Bool {
        lines.contains { line in
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  row["display"] as? String == prompt,
                  let milliseconds = (row["timestamp"] as? NSNumber)?.doubleValue else { return false }
            return milliseconds / 1000 >= since
        }
    }

    /// The owner's floor of free disk for any new seat or build, GiB (6 Dec 2026).
    public static let minimumFreeDiskGiB: Double = 15

    /// The free disk where `path` lives, GiB, read on its nearest existing folder: a new store
    /// team's folder does not exist before its first write, and `statfs` on it fails (live check
    /// of unit 1: every first open was refused). Nil when no reading can be made. O(path depth).
    public static func freeDiskGiB(at path: String) -> Double? {
        var probe = (path as NSString).standardizingPath
        while !probe.isEmpty, probe != "/", !FileManager.default.fileExists(atPath: probe) {
            probe = (probe as NSString).deletingLastPathComponent
        }
        var disk = statfs()
        guard statfs(probe.isEmpty ? "/" : probe, &disk) == 0 else { return nil }
        return Double(disk.f_bavail) * Double(disk.f_bsize) / 1_073_741_824
    }

    /// Why a new seat may not open now, or nil when it may: free disk at or above `diskFloorGiB`,
    /// and free memory above `memoryFloor` percent both now (`liveFree`) and on each of the
    /// last `trend` readings (the team's minute log, when it keeps one: `[]` means none kept).
    /// A reading that could not be made refuses: a seat never opens on silence. O(trend).
    public static func openRefusal(liveFree: Int?, trend: [Int]?, memoryFloor: Int, freeDiskGiB: Double?, diskFloorGiB: Double) -> String? {
        guard let freeDiskGiB else { return "the free disk could not be read" }
        if freeDiskGiB < diskFloorGiB {
            return String(format: "%.1f GiB of disk free, below the %.0f GiB floor: free space first", freeDiskGiB, diskFloorGiB)
        }
        guard let liveFree else { return "the free memory could not be read (memory_pressure)" }
        guard let trend else { return "the memory trend log could not be read" }
        let lowest = trend.min()
        if liveFree <= memoryFloor || (lowest.map { $0 <= memoryFloor } ?? false) {
            let history = lowest.map { ", lowest of the last \(trend.count) readings \($0) %" } ?? ""
            return "free memory \(liveFree) % now\(history); it must be above the \(memoryFloor) % floor "
                + "(team.toml [watch] open_floor_percent, default \(VmuxTeamConfig.defaultMemoryFloor); [floors] memory_percent overrides it)"
        }
        return nil
    }

    /// The model family whose model-only limit keeps an account out (`opus`, `fable`...).
    public static func family(of model: String) -> String? {
        ClaudeAccountMoveCommand.modelFamily(model)
    }
}
