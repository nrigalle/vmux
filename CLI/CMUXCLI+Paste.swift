import CMUXAgentLaunch
import Darwin
import Foundation

extension CMUXCLI {
    /// Parsed `cmux paste` arguments: the target options stay raw so the shared
    /// handle normalizers resolve them exactly like `cmux send`.
    struct PasteCommandArguments: Equatable {
        var workspace: String?
        var surface: String?
        var window: String?
        var submit = false
        /// `--force`: skip the draft and dialog check.
        var force = false
        /// `--prove`: with `--submit`, also wait for the text in the target's transcript.
        var prove = false
        /// `--no-wait`: with `--submit`, paste and press the key at once, with no proof (install A2).
        var noWait = false
        /// Positional text, or nil when the text comes from stdin (no positional
        /// text, or a lone `-` before any `--` separator).
        var text: String?
    }

    func parsePasteCommandArguments(_ commandArgs: [String]) throws -> PasteCommandArguments {
        let (workspace, rem0) = parseOption(commandArgs, name: "--workspace")
        let (surface, rem1) = parseOption(rem0, name: "--surface")
        let (window, rem2) = parseOption(rem1, name: "--window")
        var parsed = PasteCommandArguments(workspace: workspace, surface: surface, window: window)
        var positional: [String] = []
        var readsStandardInput = false
        var pastTerminator = false
        for arg in rem2 {
            if pastTerminator {
                positional.append(arg)
                continue
            }
            switch arg {
            case "--":
                pastTerminator = true
            case "--submit":
                parsed.submit = true
            case "--force":
                parsed.force = true
            case "--prove":
                parsed.prove = true
            case "--no-wait":
                parsed.noWait = true
            case "-":
                readsStandardInput = true
            default:
                // Everything here lands in an agent prompt, so a mistyped flag
                // (`--sumbit`, `-s`) or an option missing its value must fail
                // rather than be pasted. Text that starts with "-" goes after
                // the `--` terminator.
                if arg.hasPrefix("-") {
                    throw CLIError(message: String(
                        format: String(
                            localized: "cli.paste.error.unknownFlag",
                            defaultValue: "paste: unknown flag or missing value: %@ (put text that starts with - after a -- separator)"
                        ),
                        arg
                    ))
                }
                positional.append(arg)
            }
        }
        if readsStandardInput, !positional.isEmpty {
            throw CLIError(message: String(
                localized: "cli.paste.error.textAndStdin",
                defaultValue: "paste: pass text or -, not both"
            ))
        }
        parsed.text = positional.isEmpty ? nil : positional.joined(separator: " ")
        return parsed
    }

    /// `cmux paste`: deliver text through the terminal's paste path.
    ///
    /// Unlike `cmux send`, which types the text as keystrokes (every newline
    /// is Enter, `\n`-style escapes are rewritten), the text goes to
    /// `terminal.paste`, the same path as Cmd+V. Ghostty then encodes it like
    /// any paste: when the program has enabled bracketed paste (mode 2004) it
    /// arrives as one paste with newlines kept; otherwise newlines become `\r`.
    /// In both cases unsafe control bytes (ESC, NUL, BS, DEL, ^C, ^U, ^W, ^Z
    /// and similar) are replaced with spaces. The CLI itself passes the text
    /// through unchanged.
    ///
    /// Stdin, when used, is drained before the socket connects (see
    /// ``prepareStandardInputBeforeSocket(command:commandArgs:)``).
    func runPasteCommand(
        commandArgs: [String],
        client: SocketClient,
        jsonOutput: Bool,
        idFormat: CLIIDFormat,
        windowOverride: String?
    ) throws {
        let parsed = try parsePasteCommandArguments(commandArgs)
        let text: String
        if let positional = parsed.text {
            text = positional
        } else {
            text = try pasteTextFromStandardInput()
        }
        guard !text.isEmpty else {
            throw CLIError(message: Self.pasteMissingTextMessage)
        }
        try deliverTerminalPaste(
            text: text,
            command: "paste",
            workspace: parsed.workspace,
            surface: parsed.surface,
            windowRaw: parsed.window ?? windowOverride,
            submit: parsed.submit,
            force: parsed.force,
            prove: parsed.prove,
            noWait: parsed.noWait,
            client: client,
            jsonOutput: jsonOutput,
            idFormat: idFormat
        )
    }

    /// Sends `text` unchanged through `terminal.paste` and prints the result.
    /// Shared by `cmux paste` and `cmux send --paste`, so both resolve their
    /// targets and report delivery the same way. `command` names the caller
    /// in the size-limit error. Unless `force` is set, refuses to paste over
    /// a draft or into an open dialog (see ``ensureAgentPromptIsFree``).
    func deliverTerminalPaste(
        text: String,
        command: String,
        workspace: String?,
        surface: String?,
        windowRaw: String?,
        submit: Bool,
        force: Bool,
        prove: Bool = false,
        noWait: Bool = false,
        client: SocketClient,
        jsonOutput: Bool,
        idFormat: CLIIDFormat
    ) throws {
        try Self.ensureTextFitsSocketRequest(text, command: command)

        let workspaceArg = workspace
            ?? Self.callerWorkspaceForSurfaceHandle(surface, windowRaw: windowRaw)
        let surfaceArg = surface
            ?? (workspace == nil && windowRaw == nil
                ? ProcessInfo.processInfo.environment["CMUX_SURFACE_ID"]
                : nil)

        var params: [String: Any] = [
            "text": text,
            // `return` lets the host pick the agent-aware submit key (for
            // example ctrl+enter for a multi-line Claude Code prompt).
            "submit_key": submit ? "return" : "none",
        ]
        let winId = try normalizeWindowHandle(windowRaw, client: client)
        if let winId { params["window_id"] = winId }
        let wsId = try normalizeWorkspaceHandle(workspaceArg, client: client, windowHandle: winId)
        if let wsId { params["workspace_id"] = wsId }
        let sfId = try normalizeSurfaceHandle(surfaceArg, client: client, workspaceHandle: wsId, windowHandle: winId)
        if let sfId { params["surface_id"] = sfId }
        if !force {
            try ensureAgentPromptIsFree(for: .text, command: command, target: params, client: client)
        }
        // Vmux install A2: an agent pane is pasted into, Enter goes apart, and its own submit
        // event decides (`--no-wait` keeps the old fast path below).
        if submit, !force, !noWait,
           try runGuaranteedPaste(text: text, params: params, handle: surfaceArg ?? sfId ?? "focused surface", client: client, jsonOutput: jsonOutput, idFormat: idFormat) {
            return
        }

        // The box before the paste: an extra Enter later is only for a pane known to run an
        // agent with an empty box here (fix round 2, P2-B).
        let preSend = submit && !force ? Self.claudeInputBox(target: Self.inputTarget(from: params), client: client) : nil
        let pastedAt = Date().timeIntervalSince1970
        let payload = try client.sendV2(method: "terminal.paste", params: params)
        // Vmux install A, item 9: the key was sent; check the prompt left the box. Not after
        // `--force`: that answers a dialog or writes over a draft, and proves nothing (fix round
        // 1, P1-1).
        if submit, !force, !noWait, (payload["submitted"] as? Bool) == true {
            try verifySubmitIfClaudePane(text: text, since: pastedAt, params: params, client: client, prove: prove || Self.submitProvesByDefault, preSend: preSend)
        }
        if submit, (payload["submitted"] as? Bool) != true {
            // The text is already at the prompt, so this is a warning rather
            // than a failure: a caller that retried would paste it twice.
            let reason = (payload["submit_error"] as? String) ?? "unknown"
            let warning = String(
                format: String(
                    localized: "cli.paste.warning.submitFailed",
                    defaultValue: "warning: text was pasted but the submit key was not sent (%@)"
                ),
                reason
            )
            FileHandle.standardError.write(Data((warning + "\n").utf8))
        }
        printV2Payload(
            payload,
            jsonOutput: jsonOutput,
            idFormat: idFormat,
            fallbackText: pasteSummary(payload, idFormat: idFormat) + (submit && noWait ? " unverified (--no-wait)" : "")
        )
    }

    private func pasteSummary(_ payload: [String: Any], idFormat: CLIIDFormat) -> String {
        let summary = v2OKSummary(payload, idFormat: idFormat)
        guard (payload["delivery"] as? String) == "queued" else { return summary }
        let suffix = String(
            localized: "cli.send.queuedSuffix",
            defaultValue: "queued (terminal starting; input will be sent when its PTY is ready)"
        )
        return "\(summary) \(suffix)"
    }

    private static var pasteMissingTextMessage: String {
        String(
            localized: "cli.paste.error.missingText",
            defaultValue: "paste requires text as an argument or on stdin"
        )
    }

    private func pasteTextFromStandardInput() throws -> String {
        switch CLIStandardInputText.shared.read() {
        case .success(let text):
            return text
        case .failure(.interactive):
            // An interactive stdin with no text argument is almost always a
            // mistake; fail instead of silently waiting for EOF.
            throw CLIError(message: Self.pasteMissingTextMessage)
        case .failure(.invalidUTF8):
            throw CLIError(message: String(
                localized: "cli.paste.error.invalidUTF8",
                defaultValue: "paste: stdin is not valid UTF-8 text"
            ))
        case .failure(.tooLarge):
            throw Self.textTooLargeError(command: "paste")
        }
    }

    /// Text for `set-buffer` read from stdin, with set-buffer's own errors.
    func setBufferTextFromStandardInput() throws -> String {
        switch CLIStandardInputText.shared.read() {
        case .success(let text):
            return text
        case .failure(.interactive):
            throw CLIError(message: "set-buffer requires text")
        case .failure(.invalidUTF8):
            throw CLIError(message: String(
                localized: "cli.setBuffer.error.invalidUTF8",
                defaultValue: "set-buffer: stdin is not valid UTF-8 text"
            ))
        case .failure(.tooLarge):
            throw Self.textTooLargeError(command: "set-buffer")
        }
    }

    /// The text arguments of `set-buffer` after `--name` and a leading `--`,
    /// and whether they ask for stdin (none, or a lone `-`).
    func setBufferTextArguments(_ commandArgs: [String]) -> (name: String, textArgs: [String], readsStandardInput: Bool) {
        let (nameArg, rem0) = parseOption(commandArgs, name: "--name")
        let name = (nameArg?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? nameArg! : "default"
        let textArgs = Array(rem0.dropFirst(rem0.first == "--" ? 1 : 0))
        return (name, textArgs, textArgs.isEmpty || textArgs == ["-"])
    }

    /// Drains stdin for commands that take piped text, before the CLI opens
    /// and authenticates its socket. A slow producer (`slow-cmd | cmux paste`)
    /// would otherwise hold an idle connection open and can run past the
    /// socket's pre-authentication deadline. The text is cached for the
    /// command body. Argument errors surface here too, before any connection.
    func prepareStandardInputBeforeSocket(command: String, commandArgs: [String]) throws {
        switch command {
        case "paste":
            let parsed = try parsePasteCommandArguments(commandArgs)
            if parsed.text == nil {
                _ = try pasteTextFromStandardInput()
            }
        case "set-buffer":
            if setBufferTextArguments(commandArgs).readsStandardInput {
                _ = try setBufferTextFromStandardInput()
            }
        default:
            break
        }
    }

    /// The control socket buffers at most 16 MiB per request line
    /// (`ControlClientAsyncTransport.maximumBufferedBytes`). Keep the encoded
    /// text under 15 MiB so the rest of the request always fits.
    static let maximumEncodedTextBytes = 15 * 1024 * 1024

    /// Fails with a clear error when `text` would not fit in one socket
    /// request once JSON-escaped (control characters can grow sixfold).
    static func ensureTextFitsSocketRequest(_ text: String, command: String) throws {
        let rawBytes = text.utf8.count
        if rawBytes <= maximumEncodedTextBytes / 6 { return }
        guard rawBytes <= maximumEncodedTextBytes,
              let encoded = try? JSONSerialization.data(withJSONObject: [text], options: []),
              encoded.count <= maximumEncodedTextBytes else {
            throw textTooLargeError(command: command)
        }
    }

    static func textTooLargeError(command: String) -> CLIError {
        CLIError(message: String(
            format: String(
                localized: "cli.paste.error.tooLarge",
                defaultValue: "%@: text is too large; the limit is %@ MiB after JSON escaping"
            ),
            command,
            String(maximumEncodedTextBytes / (1024 * 1024))
        ))
    }

    // MARK: - Draft and dialog guard

    /// What a guarded command is about to write into a terminal.
    enum TerminalInputWriteKind {
        /// Typed or pasted text: refused over a draft or into a dialog.
        case text
        /// A single key: refused only into a dialog, because
        /// `cmux send "text"` followed by `cmux send-key enter` is the usual
        /// way to submit, and that leaves the sent text as a draft.
        case key
    }

    /// The guard for typed text: text that only presses Enter submits what
    /// is already in the prompt, like `cmux send-key enter`, so it is checked
    /// as a key.
    static func terminalInputWriteKind(forTypedText text: String) -> TerminalInputWriteKind {
        text.unicodeScalars.allSatisfy { $0 == "\r" || $0 == "\n" } ? .key : .text
    }

    /// Removes leading `--force` flags from a command's remaining arguments.
    /// Only flags before the text or key count, so `cmux send echo --force`
    /// still types `--force` as text.
    static func splitLeadingForceFlag(_ args: [String]) -> (force: Bool, rest: [String]) {
        var rest = args[...]
        var force = false
        while rest.first == "--force" {
            force = true
            rest = rest.dropFirst()
        }
        return (force, Array(rest))
    }

    /// Throws instead of letting `command` write into an agent prompt that
    /// holds a draft someone is typing, or into an open question or
    /// permission dialog. `target` carries the resolved `window_id`,
    /// `workspace_id` and `surface_id` of the write.
    ///
    /// An app that can't answer `surface.input_state` (an older build, or a
    /// remote relay that doesn't forward it) keeps the previous behavior.
    func ensureAgentPromptIsFree(
        for kind: TerminalInputWriteKind,
        command: String,
        target: [String: Any],
        client: SocketClient
    ) throws {
        var params: [String: Any] = [:]
        for key in ["window_id", "workspace_id", "surface_id"] {
            if let value = target[key] { params[key] = value }
        }
        let state: [String: Any]
        do {
            state = try client.sendV2(method: "surface.input_state", params: params)
        } catch {
            return
        }
        let dialog = state["state"] as? String == "dialog" && (state["agent"] as? Bool) == true
        let blocks: Bool
        switch kind {
        case .text:
            blocks = (state["blocks_typing"] as? Bool) == true
        case .key:
            blocks = dialog
        }
        guard blocks else { return }

        let surface = (target["surface_id"] as? String) ?? (state["surface_id"] as? String) ?? "?"
        if dialog {
            throw CLIError(message: String(
                format: String(
                    localized: "cli.send.error.dialogOpen",
                    defaultValue: "%1$@: %2$@ is waiting on a question or dialog, so nothing was sent. Retry once it is answered, or pass --force to send anyway."
                ),
                command,
                surface
            ))
        }
        throw CLIError(message: String(
            format: String(
                localized: "cli.send.error.draftPresent",
                defaultValue: "%1$@: the agent prompt in %2$@ holds text someone is typing, so nothing was sent. Retry when the prompt is clear, or pass --force to send anyway."
            ),
            command,
            surface
        ))
    }

    // MARK: - cmux send --paste

    /// Removes the leading `--paste` and `--force` flags from `cmux send`'s
    /// text arguments. Only flags before the text count, so
    /// `cmux send echo --paste` and `cmux send -- --paste` still type
    /// `--paste` as text, as before.
    static func splitSendPasteFlag(_ args: [String]) -> (usesPaste: Bool, force: Bool, textArgs: [String]) {
        let split = splitSendFlags(args)
        return (split.usesPaste, split.force, split.textArgs)
    }

    /// The same, with `--prove` too (Vmux install A, fix round 1: wait for the text in the
    /// target's transcript after a submit) and `--no-wait` (install A2: type and Enter at once,
    /// no proof, the result says `unverified`).
    static func splitSendFlags(_ args: [String]) -> (usesPaste: Bool, force: Bool, prove: Bool, noWait: Bool, textArgs: [String]) {
        var rest = args[...]
        var usesPaste = false
        var force = false
        var prove = false
        var noWait = false
        while let flag = rest.first, ["--paste", "--force", "--prove", "--no-wait"].contains(flag) {
            switch flag {
            case "--paste": usesPaste = true
            case "--force": force = true
            case "--no-wait": noWait = true
            default: prove = true
            }
            rest = rest.dropFirst()
        }
        return (usesPaste, force, prove, noWait, Array(rest))
    }

    /// The prompt line a keystroke `send` submits, or nil: the text must end in Enter and hold
    /// no other line break (fix round 1, P2-1: `"\nfoo"` submits an empty line, not `foo`).
    static func submittedLine(ofTypedText text: String) -> String? {
        var line = Substring(text)
        guard line.last == "\n" || line.last == "\r" else { return nil }
        while line.last == "\n" || line.last == "\r" { line = line.dropLast() }
        guard !line.isEmpty, !line.contains("\n"), !line.contains("\r") else { return nil }
        return String(line)
    }

    /// `cmux send` without `--paste` suggests the paste path when the text is
    /// more than this many UTF-8 bytes and has a line break. Both conditions
    /// are required so ordinary commands (short, or one long line) never see
    /// the hint.
    static let sendPasteHintMinimumUTF8Bytes = 4096

    /// Whether keystroke `send` text is large multi-line text: more than
    /// ``sendPasteHintMinimumUTF8Bytes`` UTF-8 bytes with at least one line
    /// break (a newline, or a `\n`/`\r` escape, both of which become Enter).
    static func sendTextWarrantsPasteHint(_ text: String) -> Bool {
        guard text.utf8.count > sendPasteHintMinimumUTF8Bytes else { return false }
        return text.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
    }

    /// Prints a one-line hint on stderr after a keystroke `send` of large
    /// multi-line text. Stdout and the exit status are unaffected.
    static func printSendPasteHintIfNeeded(_ text: String) {
        guard sendTextWarrantsPasteHint(text) else { return }
        let hint = String(
            localized: "cli.send.hint.usePaste",
            defaultValue: "hint: each newline was typed as Enter; for large multi-line text use cmux send --paste or cmux paste to deliver it as one paste"
        )
        FileHandle.standardError.write(Data((hint + "\n").utf8))
    }

    static var sendHelp: String {
        String(localized: "cli.help.send", defaultValue: """
        Usage: cmux send [flags] [--] <text>

        Send text to a terminal surface as keystrokes. Escape sequences: \\n and \\r send Enter, \\t sends Tab.

        For large text (for example over 4 KB, or several lines going to an agent), use --paste or cmux paste. Keystrokes press Enter at every newline, which can submit each line on its own.

        With --paste, the text goes through the same paste path as cmux paste and Cmd+V, unchanged: escape sequences such as \\n are not interpreted, and control characters such as Esc and Ctrl-C are replaced with spaces. --paste must come before the text.

        If an agent prompt in the target holds text someone is typing, or a question or permission dialog is open, nothing is sent and the command fails. --force sends anyway.

        One line ending in \\n sent to a Claude Code or Codex pane is submitted for sure: the text is typed, Enter is pressed apart, and the command waits for the agent's own prompt-submit event (up to 30 s), pressing Enter again while the text still sits in the prompt. The last line printed says what happened: OK ... submitted, or Error: ... with exit status 1.

        Flags:
          --workspace <id|ref|index>   Target workspace (default: $CMUX_WORKSPACE_ID)
          --surface <id|ref|index>     Target surface (default: $CMUX_SURFACE_ID)
          --to <a,b,...>               Send to each of these surfaces, then wait for all of them; one result line each, then a summary
          --window <id|ref|index>      Window context for workspace/surface refs and indexes
          --paste                      Paste the text instead of typing it
          --force                      Send even over a draft or into an open dialog
          --no-wait                    Type the text and Enter at once, without waiting for the proof (prints unverified)

        Example:
          cmux send "echo hello"
          cmux send --surface surface:2 "ls -la\\n"
          cmux send --to surface:2,surface:3 "Run the tests\\n"
          cmux send --paste --surface surface:2 "$(cat notes.md)"
        """)
    }

    static var pasteHelp: String {
        String(localized: "cli.help.paste", defaultValue: """
        Usage: cmux paste [flags] [--] [text | -]

        Paste text into a terminal surface through the same paste path as Cmd+V. If the running program has turned on bracketed paste, the text arrives as one paste and newlines stay inside it; otherwise each newline is sent as Enter. As with Cmd+V, control characters such as Esc, Backspace, Ctrl-C and Ctrl-U are replaced with spaces. Escape sequences such as \\n are not interpreted. With no text argument, or with - before --, the text is read from stdin. Text over 15 MiB after JSON escaping is rejected.

        If an agent prompt in the target holds text someone is typing, or a question or permission dialog is open, nothing is sent and the command fails. --force sends anyway.

        Flags:
          --workspace <id|ref|index>   Target workspace (default: $CMUX_WORKSPACE_ID)
          --surface <id|ref|index>     Target surface (default: $CMUX_SURFACE_ID)
          --window <id|ref|index>      Window context for workspace/surface refs and indexes
          --submit                     Press the agent's submit key after the paste; in a Claude Code or Codex pane, wait for the agent's prompt-submit event (up to 30 s; Error and exit 1 without it)
          --no-wait                    With --submit, press the key at once without waiting for the proof
          --force                      Send even over a draft or into an open dialog

        Example:
          git diff | cmux paste --surface surface:2
          cmux read-screen --surface surface:1 --lines 40 | cmux paste --surface surface:2
          cmux paste --surface surface:2 --submit "Review this change"
        """)
    }
}

// MARK: - Vmux install A2: the send guarantee (18 Nov 2026)

/// Timings of the guaranteed send (plan points 2 and 3).
enum GuaranteedSendTiming {
    /// Enter goes this long after the text, as its own key. Typed fast, a text's own Enter is read
    /// as part of a paste: on 18 Nov every Codex send of 10:53 needed an Enter sent apart, and
    /// install A measured 4 lost Enters in 5 Claude sends of 130 to 360 characters.
    static let enterDelay: TimeInterval = 1.0
    /// How often the app's event stream is read while proofs are awaited.
    static let pollInterval: TimeInterval = 0.25
    /// The least time between two looks at a pane's box (and so between two Enter presses):
    /// submit events came 0.05 to 3 s after Enter.
    static let recheckInterval: TimeInterval = 2.0
    /// With no submit event this long after the first Enter, the send fails (plan point 3).
    static let proofTimeout: TimeInterval = 30
    /// The most extra Enter presses on one pane.
    static let maxExtraPresses = 8
}

/// One pane of a guaranteed send, and how far it got. A class: the wait loop updates many panes.
final class GuaranteedSendTarget {
    /// The resolved `window_id`, `workspace_id` and `surface_id`.
    var target: [String: String]
    /// The pane's id, upper-cased, as the events name it.
    let surfaceID: String
    /// What is printed for the pane: the given handle, then its ref once the text is typed.
    var label: String
    /// The agent-pane verdict (``AgentPaneRule``).
    let verdict: AgentPaneRule.Verdict
    /// The pane's Claude transcript, for the proof when the event stream is refused.
    let transcript: String?
    var typedAt: Date?
    var firstPress: Date?
    var lastCheck: Date?
    var extraPresses = 0
    /// The drawn draft length at the previous look, when the box read `draft`.
    var previousDraftLength: Int?
    /// The text's head was seen in the prompt row at some look.
    var textSeen = false
    /// The box at the last look, and why the last look did not press.
    var lastBox = "unknown"
    var lastHold = ""
    /// The result line once known, and whether it is a failure.
    var line: String?
    var failed = false

    /// Creates a pane that is about to be typed into.
    init(target: [String: String], surfaceID: String, label: String, verdict: AgentPaneRule.Verdict, transcript: String?) {
        self.target = target
        self.surfaceID = surfaceID.uppercased()
        self.label = label
        self.verdict = verdict
        self.transcript = transcript
    }

    /// Records the result line.
    func finish(_ line: String, failed: Bool = false) {
        self.line = line
        self.failed = failed
    }
}

extension CMUXCLI {
    /// `cmux send` typed as keystrokes, to one pane or to each pane of `--to` (plan points 1 to 6).
    /// A pane that runs an agent (``AgentPaneRule``) gets the guarantee when the text is one line
    /// ending in Enter: the text is typed, Enter goes apart, and the agent's own submit event
    /// decides. `--no-wait`, `--force`, other panes and text that does not end in Enter are typed
    /// as before. Prints one result line per pane on stdout, then a summary line for several
    /// panes, so the outcome is always the last line; exits 1 when a pane failed.
    /// - Parameter targets: Each pane's resolved `window_id`, `workspace_id` and `surface_id`,
    ///   with the handle it was given.
    func runKeystrokeSend(text: String, targets: [(params: [String: Any], handle: String)], force: Bool, noWait: Bool, prove: Bool, client: SocketClient, jsonOutput: Bool, idFormat: CLIIDFormat) throws {
        let line = force ? nil : Self.submittedLine(ofTypedText: text)
        // One read of the process table for every pane (a few ms).
        let scan = force ? [:] : ForegroundAgentScan.snapshot(appTerminals: appTerminalNames(client: client))
        var results: [GuaranteedSendTarget] = []
        var waiting: [GuaranteedSendTarget] = []
        for (params, handle) in targets {
            if force {
                // `--force` answers a dialog or writes over a draft: no guard and no check.
                let payload = try client.sendV2(method: "surface.send_text", params: params)
                printV2Payload(payload, jsonOutput: jsonOutput, idFormat: idFormat, fallbackText: v2SendSummary(payload, idFormat: idFormat))
                continue
            }
            let pane = preparedPane(params: params, handle: handle, scan: scan, client: client)
            results.append(pane)
            do {
                guard pane.verdict.isAgent else {
                    // Not an agent pane: exactly as before install A2.
                    try ensureAgentPromptIsFree(for: Self.terminalInputWriteKind(forTypedText: text), command: "send", target: params, client: client)
                    let payload = try client.sendV2(method: "surface.send_text", params: params)
                    if targets.count == 1 {
                        // One pane with no agent: the old output, `--json` included.
                        printV2Payload(payload, jsonOutput: jsonOutput, idFormat: idFormat, fallbackText: v2SendSummary(payload, idFormat: idFormat))
                        return
                    }
                    pane.finish(v2SendSummary(payload, idFormat: idFormat))
                    continue
                }
                try refuseOverDraftOrDialog(pane, kind: Self.terminalInputWriteKind(forTypedText: text), command: "send", client: client)
                guard let line, !noWait else {
                    let payload = try client.sendV2(method: "surface.send_text", params: params)
                    pane.finish(v2SendSummary(payload, idFormat: idFormat) + (line != nil ? " unverified (--no-wait)" : ""))
                    continue
                }
                if ClaudeTranscriptEvidence.isCommand(line) {
                    // Slash and shell commands keep install A's rule: their own record or the box.
                    let sentAt = Date().timeIntervalSince1970
                    let payload = try client.sendV2(method: "surface.send_text", params: params)
                    pane.label = formatHandle(payload, kind: "surface", idFormat: idFormat) ?? pane.label
                    let outcome = try confirmSubmit(text: line, since: sentAt, target: pane.target, transcript: pane.transcript, client: client, prove: prove) ?? "unverified"
                    pane.finish("OK \(pane.label) \(outcome)")
                    continue
                }
                waiting.append(pane)
            } catch {
                // One pane alone keeps the old error path for a pane with no agent.
                if targets.count == 1, !pane.verdict.isAgent { throw error }
                pane.finish("Error: \(pane.label): \(Self.oneLine(error))", failed: true)
            }
        }
        if let line, !waiting.isEmpty {
            // The proof starts from the bus's sequence before any typing.
            var cursor: Int64?
            var streamError: String?
            do { cursor = try readSubmitEvents(after: nil, client: client).latest } catch { streamError = Self.oneLine(error) }
            let sentAt = Date().timeIntervalSince1970
            for pane in waiting {
                var typed: [String: Any] = pane.target
                typed["text"] = line
                do {
                    let payload = try client.sendV2(method: "surface.send_text", params: typed)
                    pane.label = formatHandle(payload, kind: "surface", idFormat: idFormat) ?? pane.label
                    pane.typedAt = Date()
                } catch {
                    pane.finish("Error: \(pane.label): \(Self.oneLine(error))", failed: true)
                }
            }
            awaitGuaranteedSubmits(waiting, text: line, sentAt: sentAt, cursor: cursor, streamError: streamError, client: client)
        }
        guard !force else { return }
        printSendResults(results, jsonOutput: jsonOutput)
    }

    /// The terminal name the app reports for each pane (`system.tree`, every window), by
    /// upper-cased pane id; empty when the app does not answer. The process scan uses it only
    /// for a pane none of whose processes carries a readable id (a plain shell).
    func appTerminalNames(client: SocketClient) -> [String: String] {
        guard let tree = try? client.sendV2(method: "system.tree", params: ["all_windows": true]) else { return [:] }
        var names: [String: String] = [:]
        for window in tree["windows"] as? [[String: Any]] ?? [] {
            for workspace in window["workspaces"] as? [[String: Any]] ?? [] {
                for pane in workspace["panes"] as? [[String: Any]] ?? [] {
                    for surface in pane["surfaces"] as? [[String: Any]] ?? [] {
                        guard let id = surface["id"] as? String, let tty = surface["tty"] as? String else { continue }
                        names[id.uppercased()] = tty
                    }
                }
            }
        }
        return names
    }

    /// Reads a pane's box and the process table's word, and classifies it (plan point 4).
    func preparedPane(params: [String: Any], handle: String, scan: [String: PaneForeground], client: SocketClient) -> GuaranteedSendTarget {
        var ids = Self.inputTarget(from: params)
        let box = try? client.sendV2(method: "surface.input_state", params: ids)
        // A ref or an index is not the id the events and the process table use: the app names it.
        if ids["surface_id"].flatMap(UUID.init(uuidString:)) == nil, let resolved = box?["surface_id"] as? String {
            ids["surface_id"] = resolved
        }
        let surface = (ids["surface_id"] ?? "").uppercased()
        let reading = SubmitBoxReading(result: box)
        let verdict = AgentPaneRule.classify(foreground: scan[surface] ?? .notFound, appAgent: reading.agent, screenState: reading.state)
        let transcript = surface.isEmpty ? nil : Self.claudeSessionRecord(surfaceId: surface)?.transcriptPath
        let pane = GuaranteedSendTarget(target: ids, surfaceID: surface, label: handle, verdict: verdict, transcript: transcript)
        pane.lastBox = reading.state ?? "unknown"
        pane.previousDraftLength = reading.state == "draft" ? reading.draftLength : nil
        return pane
    }

    /// The draft guard for an agent pane by the plan's rule (point 4), which the app's own guard
    /// misses when it does not know the agent yet (NS-PRECOND, 18 Nov: a second message merged
    /// into the first). Text is refused over a draft or a dialog, a lone Enter only into a dialog.
    func refuseOverDraftOrDialog(_ pane: GuaranteedSendTarget, kind: TerminalInputWriteKind, command: String, client: SocketClient) throws {
        let box = SubmitBoxReading(result: try? client.sendV2(method: "surface.input_state", params: pane.target))
        let surface = pane.target["surface_id"] ?? pane.label
        if box.state == "dialog" {
            throw CLIError(message: String(
                format: String(localized: "cli.send.error.dialogOpen", defaultValue: "%1$@: %2$@ is waiting on a question or dialog, so nothing was sent. Retry once it is answered, or pass --force to send anyway."),
                command, surface
            ))
        }
        if kind == .text, box.state == "draft" {
            throw CLIError(message: String(
                format: String(localized: "cli.send.error.draftPresent", defaultValue: "%1$@: the agent prompt in %2$@ holds text someone is typing, so nothing was sent. Retry when the prompt is clear, or pass --force to send anyway."),
                command, surface
            ))
        }
    }

    /// Prints each pane's line, then, for several panes, a summary line; exits 1 when one failed.
    func printSendResults(_ panes: [GuaranteedSendTarget], jsonOutput: Bool) {
        let failures = panes.filter(\.failed)
        if jsonOutput {
            let rows: [[String: Any]] = panes.map { ["surface": $0.label, "ok": !$0.failed, "result": $0.line ?? ""] }
            print(jsonString(["ok": failures.isEmpty, "results": rows]))
        } else {
            for pane in panes { print(pane.line ?? "Error: \(pane.label): no result") }
            if panes.count > 1 {
                print(failures.isEmpty
                    ? "OK \(panes.count) of \(panes.count) sends done"
                    : "Error: \(failures.count) of \(panes.count) sends failed: \(failures.map(\.label).joined(separator: ", "))")
            }
        }
        guard failures.isEmpty else {
            fflush(stdout)
            Darwin.exit(1)
        }
    }

    /// The submit events after `cursor` and the bus's latest sequence, read on a second
    /// connection (a stream holds its connection until it ends). With no cursor, only the latest
    /// sequence: the point a send starts from. Throws when the app refuses the stream, as it did
    /// for the watcher just after the restart of 18 Nov (10:51:37).
    func readSubmitEvents(after cursor: Int64?, client: SocketClient) throws -> (events: [SubmitEvent], latest: Int64, gap: Bool) {
        struct Done: Error {}
        let stream = SocketClient(path: client.socketPath)
        defer { stream.close() }
        let deadline = Date().addingTimeInterval(3)
        try stream.connect(deadline: deadline)
        if client.hasConfiguredAuthentication {
            stream.configureAuthentication(password: client.configuredAuthenticationPassword)
            try stream.authenticateIfNeeded(responseTimeout: 3, deadline: deadline)
        } else {
            try authenticateClientIfNeeded(stream, explicitPassword: nil, socketPath: client.socketPath, responseTimeout: 3, deadline: deadline)
        }
        var params: [String: Any] = ["names": [SubmitEvent.eventName], "include_heartbeats": false]
        if let cursor { params["after_seq"] = NSNumber(value: cursor) }
        var events: [SubmitEvent] = []
        var expected = 0
        var seen = 0
        var latest = cursor ?? 0
        var gap = false
        do {
            try stream.streamV2(method: "events.stream", params: params, deadline: deadline) { raw in
                guard !raw.isEmpty, let frame = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else { return }
                if frame["ok"] as? Bool == false {
                    throw CLIError(message: ((frame["error"] as? [String: Any])?["message"] as? String) ?? "event stream error")
                }
                switch frame["type"] as? String {
                case "ack":
                    // The ack says how many past events follow; then the stream would go live.
                    expected = (frame["replay_count"] as? NSNumber)?.intValue ?? 0
                    let resume = frame["resume"] as? [String: Any]
                    latest = (resume?["latest_seq"] as? NSNumber)?.int64Value ?? latest
                    gap = (resume?["gap"] as? Bool) == true
                    if expected == 0 { throw Done() }
                case "event":
                    seen += 1
                    if let event = SubmitEvent(frame: frame) { events.append(event) }
                    if seen >= expected { throw Done() }
                default:
                    break
                }
            }
        } catch is Done {}
        return (events, latest, gap)
    }

    /// Presses Enter apart for each typed pane, then waits for each pane's submit event, pressing
    /// again while ``SubmitPressPolicy`` allows, until the event comes or
    /// ``GuaranteedSendTiming/proofTimeout`` passes. Fills each pane's result line.
    /// - Parameters:
    ///   - text: The sent line, without its Enter.
    ///   - sentAt: When the typing started (seconds since 1970), for the transcript fallback.
    ///   - cursor: The bus's sequence before the typing; nil when the stream was refused.
    ///   - streamError: Why the stream was refused, if it was: then a Claude pane is proven by its
    ///     transcript, never taken as sent, and another pane is at best `UNVERIFIED`.
    func awaitGuaranteedSubmits(_ panes: [GuaranteedSendTarget], text: String, sentAt: Double, cursor startCursor: Int64?, streamError startError: String?, client: SocketClient) {
        var cursor = startCursor
        var streamError = startError
        let head = SubmitPressPolicy.head(of: text)
        for pane in panes where pane.line == nil {
            if let typedAt = pane.typedAt {
                let wait = typedAt.addingTimeInterval(GuaranteedSendTiming.enterDelay).timeIntervalSinceNow
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            }
            // A look before Enter gives the draft length the policy compares against.
            _ = lookAtBox(pane, head: head, client: client)
            pressEnter(pane, text: text, client: client)
            pane.firstPress = Date()
            pane.lastCheck = pane.firstPress
        }
        while panes.contains(where: { $0.line == nil }) {
            if streamError == nil, let current = cursor {
                do {
                    let read = try readSubmitEvents(after: current, client: client)
                    if read.gap {
                        streamError = "the stream skipped events"
                    } else {
                        for event in read.events.sorted(by: { $0.sequence < $1.sequence }) {
                            guard let pane = panes.first(where: { $0.line == nil && $0.surfaceID == event.surfaceID }) else { continue }
                            settle(pane, event: event, text: text)
                        }
                        cursor = max(current, read.latest)
                    }
                } catch {
                    streamError = Self.oneLine(error)
                }
            }
            let now = Date()
            for pane in panes where pane.line == nil {
                if let streamError, let transcript = pane.transcript, proveByTranscript(pane, text: text, sentAt: sentAt, transcript: transcript, streamError: streamError) { continue }
                guard let firstPress = pane.firstPress else { continue }
                if now.timeIntervalSince(firstPress) >= GuaranteedSendTiming.proofTimeout {
                    let proof = streamError.map { "the app's event stream was refused (\($0)) and no proof came" } ?? "the agent reported no prompt within \(Int(GuaranteedSendTiming.proofTimeout)) s"
                    pane.finish("Error: \(pane.label) not submitted: \(proof) (box: \(pane.lastBox); \(pane.extraPresses) more Enter presses\(pane.lastHold.isEmpty ? "" : "; last: \(pane.lastHold)")). Check the pane; to submit what is there: cmux send-key --surface \(pane.target["surface_id"] ?? pane.label) enter", failed: true)
                    continue
                }
                guard now.timeIntervalSince(pane.lastCheck ?? firstPress) >= GuaranteedSendTiming.recheckInterval else { continue }
                pane.lastCheck = now
                let previous = pane.previousDraftLength
                let (box, screen) = lookAtBox(pane, head: head, client: client)
                if let streamError, pane.transcript == nil, box.state == "empty" {
                    // Nothing can prove it, but the box let the text go: say so, never "OK".
                    pane.finish("UNVERIFIED \(pane.label): typed and Enter pressed, and the box is empty, but the app's event stream was refused (\(streamError)), so the submit is not proven")
                    continue
                }
                guard pane.extraPresses < GuaranteedSendTiming.maxExtraPresses else { continue }
                let decision = SubmitPressPolicy.decide(box: box, previousDraftLength: previous, screen: screen, textHead: head, textSeen: pane.textSeen)
                guard decision.press else {
                    pane.lastHold = decision.reason
                    continue
                }
                pressEnter(pane, text: text, client: client)
                pane.extraPresses += 1
                ClaudeAccountStore.standard().log([ClaudeAccountEvent("submit-retry", [("surface", pane.surfaceID), ("press", String(pane.extraPresses)), ("box", pane.lastBox)])])
            }
            if panes.contains(where: { $0.line == nil }) { Thread.sleep(forTimeInterval: GuaranteedSendTiming.pollInterval) }
        }
    }

    /// One look at a pane: its box, and its screen for the menu and draft checks. Records the box,
    /// the draft length and whether the text's head is in the prompt row.
    func lookAtBox(_ pane: GuaranteedSendTarget, head: String, client: SocketClient) -> (SubmitBoxReading, String?) {
        let box = SubmitBoxReading(result: try? client.sendV2(method: "surface.input_state", params: pane.target))
        let screen = (try? client.sendV2(method: "surface.read_text", params: pane.target))?["text"] as? String
        pane.lastBox = box.state ?? "unknown"
        pane.previousDraftLength = box.state == "draft" ? box.draftLength : nil
        if let screen, SubmitPressPolicy.promptRowHolds(head: head, screen: screen) { pane.textSeen = true }
        return (box, screen)
    }

    /// Presses the pane's submit key: Enter, or Ctrl+Enter for a multi-line text in a pane not
    /// known to run Codex (the app's own rule for Claude, `TextBoxAgentDetection`).
    func pressEnter(_ pane: GuaranteedSendTarget, text: String, client: SocketClient) {
        let multiLine = text.contains("\n") || text.contains("\r")
        let key = multiLine && pane.verdict.kind != .codex ? "ctrl+enter" : "enter"
        _ = try? client.sendV2(method: "surface.send_key", params: pane.target.merging(["key": key]) { _, new in new })
    }

    /// Settles a pane from its submit event, by the prompt's length (plan point 1).
    func settle(_ pane: GuaranteedSendTarget, event: SubmitEvent, text: String) {
        let seconds = String(format: "%.1f", Date().timeIntervalSince(pane.firstPress ?? Date()))
        let presses = pane.extraPresses == 0 ? "" : ", \(pane.extraPresses) more Enter"
        switch SubmitProof.judge(sent: text, promptLength: event.promptLength) {
        case .exact:
            pane.finish("OK \(pane.label) submitted (\(seconds) s\(presses))")
        case .unmeasured:
            pane.finish("OK \(pane.label) submitted (\(seconds) s\(presses); the agent gave no length)")
        case .merged(let extra):
            pane.finish("OK \(pane.label) submitted (\(seconds) s\(presses)); warning: the prompt held \(extra) more characters than were sent, so other text went in with it")
        case .lost(let missing):
            pane.finish("Error: \(pane.label): submitted, but \(missing) of \(SubmitProof.expectedLength(of: text)) characters did not reach the agent; check the pane", failed: true)
        }
    }

    /// The fallback when the event stream is refused: the text in the pane's Claude transcript,
    /// as a prompt or queued (install A's proof). Returns true when it settled the pane.
    func proveByTranscript(_ pane: GuaranteedSendTarget, text: String, sentAt: Double, transcript: String, streamError: String) -> Bool {
        let lines = ClaudeUsageReader.tailLines(ofFileAt: transcript, maxBytes: 524_288)
        switch ClaudeTranscriptEvidence.submitEvidence(text: text, since: sentAt, transcriptLines: lines) {
        case .sent, .queued:
            pane.finish("OK \(pane.label) submitted (proven by its transcript; the event stream was refused: \(streamError))")
            return true
        case .differs, .none:
            return false
        }
    }

    /// `cmux paste --submit` into an agent pane (plan points 1 to 3): the text is pasted, Enter
    /// goes apart, and the agent's submit event decides. Prints the result line and exits 1 on a
    /// failure. Returns false when the pane is not one for the guarantee (the caller pastes as
    /// before).
    func runGuaranteedPaste(text: String, params: [String: Any], handle: String, client: SocketClient, jsonOutput: Bool, idFormat: CLIIDFormat) throws -> Bool {
        guard !ClaudeTranscriptEvidence.isCommand(text) else { return false }
        let scan = ForegroundAgentScan.snapshot(appTerminals: appTerminalNames(client: client))
        let pane = preparedPane(params: params, handle: handle, scan: scan, client: client)
        guard pane.verdict.isAgent else { return false }
        try refuseOverDraftOrDialog(pane, kind: .text, command: "paste", client: client)
        var cursor: Int64?
        var streamError: String?
        do { cursor = try readSubmitEvents(after: nil, client: client).latest } catch { streamError = Self.oneLine(error) }
        let sentAt = Date().timeIntervalSince1970
        var pasted = params
        pasted["submit_key"] = "none"
        let payload = try client.sendV2(method: "terminal.paste", params: pasted)
        pane.label = formatHandle(payload, kind: "surface", idFormat: idFormat) ?? pane.label
        pane.typedAt = Date()
        awaitGuaranteedSubmits([pane], text: text, sentAt: sentAt, cursor: cursor, streamError: streamError, client: client)
        printSendResults([pane], jsonOutput: jsonOutput)
        return true
    }
}

/// Standard input read once per CLI process and cached, so a command can drain
/// it before connecting to the socket and use the same text afterwards.
final class CLIStandardInputText: @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// Stdin is a terminal, so there is no piped text to read.
        case interactive
        case invalidUTF8
        case tooLarge
    }

    static let shared = CLIStandardInputText()

    private let lock = NSLock()
    private var cached: Result<String, Failure>?

    func read() -> Result<String, Failure> {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let result = Self.readStandardInput()
        cached = result
        return result
    }

    private static func readStandardInput() -> Result<String, Failure> {
        if isatty(STDIN_FILENO) == 1 { return .failure(.interactive) }
        // Stop reading past the socket limit instead of buffering an
        // unbounded producer; the command fails either way.
        let limit = CMUXCLI.maximumEncodedTextBytes
        var data = Data()
        let handle = FileHandle.standardInput
        while true {
            let chunk = handle.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > limit { return .failure(.tooLarge) }
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(.invalidUTF8)
        }
        return .success(text)
    }
}
