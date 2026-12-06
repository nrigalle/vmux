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

    /// The POSIX text run in the new pane's login shell: go to the team folder, select the
    /// account, name the seat, put the team's `scripts/team-bin` first on PATH when it exists,
    /// then replace the shell with the wrapper shim. A pane without the shim fails at once.
    public static func innerCommand(folder: String, seat: String, model: String, prompt: String, account: ClaudeAccount?, teamBin: String?) -> String {
        let quote = ClaudeAccountStore.shellQuote
        var text = "cd \(quote(folder)) || exit 1; "
        if let account { text += ClaudeAccountStore.shellSelection(of: account) }
        // The seat's team folder reaches its hooks (`cmux team idle-gate`) and its own commands.
        text += "export TEAM_SEAT=\(quote(seat)) VMUX_TEAM_FOLDER=\(quote(folder)); "
        if let teamBin { text += "export PATH=\(quote(teamBin))\":$PATH\"; " }
        text += #"exec "${CMUX_CLAUDE_WRAPPER_SHIM:?no wrapper shim in this pane}" --model "#
        return text + quote(model) + " --dangerously-skip-permissions " + quote(prompt)
    }

    /// The full `surface.respawn` command: the login shell (`$SHELL -l -i -c`) running
    /// ``innerCommand(folder:seat:model:prompt:account:teamBin:)`` under `/bin/sh -c`.
    public static func startCommand(folder: String, seat: String, model: String, prompt: String, account: ClaudeAccount?, teamBin: String?) -> String {
        let quote = ClaudeAccountStore.shellQuote
        let inner = "/bin/sh -c " + quote(innerCommand(folder: folder, seat: seat, model: model, prompt: prompt, account: account, teamBin: teamBin))
        let launcher = #"exec "${SHELL:-/bin/zsh}" -l -i -c "$1""#
        return "/bin/sh -c " + quote(launcher) + " vmux-team-open " + quote(inner)
    }

    /// The model family whose model-only limit keeps an account out (`opus`, `fable`...).
    public static func family(of model: String) -> String? {
        ClaudeAccountMoveCommand.modelFamily(model)
    }
}
