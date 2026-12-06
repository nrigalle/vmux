import Foundation

/// Builds the command a moved Claude session is respawned with: the same resume cmux's own
/// restore uses (`claude --resume <id>` through the wrapper, launch flags kept by
/// ``AgentResumeArgv``), on another account, with one message as its first prompt.
///
/// Environment (review round 1, P1-4): the mover runs in the app's hook delivery process,
/// whose PATH is the app's short one, so nothing is taken from its PATH. The respawn starts
/// the person's own login shell (`$SHELL -l -i -c`), which sets PATH the way a new pane does;
/// then the app's `bin` folder goes first (as for a team hire) and the account is selected.
/// Never Claude's limit menu: the old process is ended by the respawn, nothing is typed.
public enum ClaudeAccountMoveCommand {
    /// Captured launch variables carried to the replacement (computer use off for members).
    /// No secret is among them; each must be in ``AgentLaunchEnvironmentPolicy``'s list to
    /// reach the mover.
    static let carriedVariables = ["CMUX_COMPUTER_USE_MCP_DISABLED"]

    /// The resume command (POSIX) without any account selection, or nil when the session's
    /// launch cannot be resumed as a plain `claude` (a launcher such as `cmux claude-teams`).
    /// - Parameters:
    ///   - launchArguments: The captured launch argv, executable first.
    ///   - environment: The captured launch variables, for ``carriedVariables``.
    ///   - pathFirst: A folder put first on PATH (the app's `bin`), nil for none.
    ///   - model: The model the session runs on now (its last reply's), which replaces any
    ///     launch `--model` (install A, item 4: a move replayed the launch arguments, so a
    ///     seat switched to Opus went back to Fable at its next move). Nil, or a value that is
    ///     not a plain model id, keeps the launch arguments as they are.
    public static func resumeCommand(
        sessionID: String,
        executablePath: String?,
        launchArguments: [String],
        launcher: String?,
        permissionMode: String?,
        workingDirectory: String?,
        environment: [String: String],
        pathFirst: String? = nil,
        message: String = ClaudeAccountService.movedMessage,
        model: String? = nil
    ) -> String? {
        let resolution = AgentResumeArgv().launcherResolution(launcher: launcher, sessionId: sessionID, executablePath: executablePath, arguments: launchArguments)
        guard case .passthrough = resolution,
              let argv = AgentResumeArgv().builtInKind(kind: "claude", sessionId: sessionID, executablePath: executablePath, arguments: launchArguments, observedPermissionMode: permissionMode) else { return nil }
        let parts = withModel(model, in: AgentLaunchSanitizer.removingSavedWorkingDirectoryOptions(from: argv, workingDirectory: workingDirectory))
        // A trailing `--` would turn the message into a file name; only add it as a prompt.
        let withMessage = parts.contains("--") ? parts : parts + [message]
        var command = wrappedClaudeCommand(parts: withMessage)
        // The transcript is found by its folder: no resume runs if the folder is gone.
        if let dir = workingDirectory, !dir.isEmpty {
            command = "cd -- \(ClaudeAccountStore.shellQuote(dir)) && " + command
        }
        var exports = carriedVariables.compactMap { key in environment[key].map { "export \(key)=\(ClaudeAccountStore.shellQuote($0)); " } }.joined()
        if let pathFirst, !pathFirst.isEmpty {
            exports = "export PATH=\(ClaudeAccountStore.shellQuote(pathFirst)):\"$PATH\"; " + exports
        }
        return exports + command
    }

    /// The resume command to run for a session that was on account `from`: unchanged when it
    /// goes to another account, and with ``ClaudeAccountService/sameAccountMessage`` when it
    /// starts again on the same one (it must not be told it changed account).
    public static func resume(_ resume: String, from: String?, to target: ClaudeAccount) -> String {
        guard from == target.id else { return resume }
        // A parked command saved by a tool built before 16 Nov holds the older text.
        return ([ClaudeAccountService.movedMessage] + ClaudeAccountService.legacyMovedMessages).reduce(resume) {
            $0.replacingOccurrences(of: $1, with: ClaudeAccountService.sameAccountMessage)
        }
    }

    /// The resume argv with every `--model X` / `--model=X` before a `--` replaced by one
    /// `--model <model>`, put where the first one was (else before the `--`, else at the end).
    /// Unchanged for a nil or non-plain model (``ClaudeTranscriptEvidence/isPlainModelID(_:)``).
    static func withModel(_ model: String?, in parts: [String]) -> [String] {
        guard let model, ClaudeTranscriptEvidence.isPlainModelID(model) else { return parts }
        // A launch model of the same family is kept as written (fix round 1, P3): an alias such
        // as `opusplan` or an id such as `claude-opus-5-5[1m]` says more than the reply's id.
        if let launched = launchModel(in: parts), modelFamily(launched) == ClaudeTranscriptEvidence.family(of: model) { return parts }
        var out: [String] = []
        var insertAt: Int?
        var index = 0
        while index < parts.count {
            let word = parts[index]
            if word == "--" {
                out.append(contentsOf: parts[index...])
                break
            }
            if word == "--model" || word.hasPrefix("--model=") {
                if insertAt == nil { insertAt = out.count }
                index += word == "--model" ? 2 : 1
                continue
            }
            out.append(word)
            index += 1
        }
        let at = insertAt ?? out.firstIndex(of: "--") ?? out.count
        out.insert(contentsOf: ["--model", model], at: at)
        return out
    }

    /// The value of the first `--model` (or `--model=`) before a `--`, or nil.
    static func launchModel(in parts: [String]) -> String? {
        for (index, word) in parts.enumerated() {
            if word == "--" { return nil }
            if word == "--model", index + 1 < parts.count { return parts[index + 1] }
            if word.hasPrefix("--model=") { return String(word.dropFirst("--model=".count)) }
        }
        return nil
    }

    /// The family of a model id or alias: `claude-opus-5-5[1m]` and `opusplan` give `opus`,
    /// `sonnet` gives `sonnet`; nil for anything else.
    static func modelFamily(_ value: String) -> String? {
        if value.hasPrefix("claude-") { return ClaudeTranscriptEvidence.family(of: value) }
        var alias = value.lowercased()
        if let bracket = alias.firstIndex(of: "[") { alias = String(alias[..<bracket]) }
        if alias.hasSuffix("plan") { alias = String(alias.dropLast("plan".count)) }
        return ["opus", "sonnet", "haiku", "fable"].contains(alias) ? alias : nil
    }

    /// POSIX text that sets `vmux_claude` to the program a respawned pane starts Claude with:
    /// the pane's wrapper shim when its file is executable, else the app's bundled wrapper
    /// beside `CMUX_BUNDLED_CLI_PATH`, else the `claude` found on PATH. Only the first two
    /// install cmux's hooks; a plain `claude` runs without them and cannot be restored
    /// (13 Nov 2026 finding). The shim file can be gone while its variable is still set.
    static let wrapperSelection = #"vmux_claude=claude; "#
        + #"if [ -x "${CMUX_CLAUDE_WRAPPER_SHIM:-}" ]; then vmux_claude=$CMUX_CLAUDE_WRAPPER_SHIM; "#
        + #"elif [ -n "${CMUX_BUNDLED_CLI_PATH:-}" ] && [ -x "${CMUX_BUNDLED_CLI_PATH%/*}/cmux-claude-wrapper" ]; then "#
        + #"vmux_claude=${CMUX_BUNDLED_CLI_PATH%/*}/cmux-claude-wrapper; fi; "#

    /// Renders the resume argv as one `/bin/sh -c` word, so any shell can run it, with the
    /// bare `claude` replaced by the program ``wrapperSelection`` chose. An argv whose
    /// executable is not a bare `claude` is rendered as cmux's own resume renders it.
    static func wrappedClaudeCommand(parts: [String]) -> String {
        let quote = ClaudeAccountStore.shellQuote
        var words = AgentResumeArgv.renderingClaudeWrapperExecutable(parts: parts, quote: quote)
        guard let index = words.firstIndex(of: AgentResumeArgv.claudeWrapperShellExecutableToken) else {
            return AgentResumeArgv.renderedPortableClaudeResumeShellCommand(parts: parts, quote: quote)
        }
        words[index] = #""$vmux_claude""#
        return "/bin/sh -c " + quote(wrapperSelection + "exec " + words.joined(separator: " "))
    }

    /// The POSIX text run inside the person's shell: select the account, then resume.
    public static func innerCommand(resume: String, on account: ClaudeAccount) -> String {
        ClaudeAccountStore.shellSelection(of: account) + resume
    }

    /// The full respawn start command: the person's login shell (`$SHELL -l -i -c`, so PATH
    /// and their setup are those of a new pane), running `/bin/sh -c '<select>; <resume>'`
    /// so the inner text is POSIX whatever that shell is (zsh, bash, fish).
    public static func startCommand(resume: String, on account: ClaudeAccount) -> String {
        let inner = "/bin/sh -c " + ClaudeAccountStore.shellQuote(innerCommand(resume: resume, on: account))
        let launcher = #"exec "${SHELL:-/bin/zsh}" -l -i -c "$1""#
        return "/bin/sh -c " + ClaudeAccountStore.shellQuote(launcher) + " vmux-account-move " + ClaudeAccountStore.shellQuote(inner)
    }
}
