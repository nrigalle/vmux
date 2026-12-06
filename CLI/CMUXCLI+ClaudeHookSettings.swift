import Foundation
import CMUXAgentLaunch

extension CMUXCLI {
    /// Emits the complete cmux-owned Claude settings object without contacting
    /// the app socket. Non-decision hooks only admit immutable events to the
    /// app-owned ordered queue, through the session's hook spool when the
    /// wrapper started a forwarder; decision hooks remain direct and synchronous.
    func emitClaudeWrapperInjectSettings() throws {
        let hookCLI = #""${CMUX_CLAUDE_HOOK_CMUX_BIN:-cmux}""#
        let lifecycleDefinitions: [(
            event: String,
            matcher: String,
            subcommand: String
        )] = [
            ("SessionStart", "", "session-start"),
            ("Stop", "", "stop"),
            // Claude Code fires StopFailure instead of Stop when a turn dies
            // on an API error (usage limit, dropped connection, overload).
            ("StopFailure", "", "stop"),
            ("SessionEnd", "", "session-end"),
            ("Notification", "", "notification"),
            ("UserPromptSubmit", "", "prompt-submit"),
        ]

        var hooks: [String: [[String: Any]]] = [:]
        for definition in lifecycleDefinitions {
            hooks[definition.event, default: []].append(Self.claudeQueuedHookGroup(
                matcher: definition.matcher,
                subcommand: definition.subcommand
            ))
        }

        hooks["Stop", default: []].append(contentsOf: [
            Self.claudeQueuedHookGroup(
                subcommand: "feed"
            ),
            Self.claudeHookGroup(
                command: "\(hookCLI) hooks claude auto-name",
                timeout: 120,
                isAsync: true
            ),
        ])
        // Agent messages (`cmux agent message`) reach Claude through hooks,
        // never through the terminal, so they cannot land in a draft. The
        // wait hook runs in the background after every start and stop and
        // wakes an idle session by exiting 2 (`asyncRewake`; `async` keeps a
        // Claude Code without `asyncRewake` from blocking on it); the prompt
        // hook attaches anything still queued when the human submits first.
        // The drain must never exit 2, which would erase the human's prompt.
        let inboxWait = Self.claudeHookGroup(
            command: "\(hookCLI) hooks claude inbox-wait",
            timeout: Self.claudeInboxWaitTimeoutSeconds,
            isAsync: true,
            isAsyncRewake: true
        )
        // A team seat whose team opted in (`TEAM_SEAT` names a seat and `CMUX_TEAM_IDLE_GATE=1`,
        // as `cmux team open` exports for `[watch] idle_gate = true`) also gets the idle gate
        // first: a synchronous Stop hook that refuses the stop once while the seat builds an open
        // unit with no staged or held event. Other sessions, and seats of a team that did not opt
        // in, get no extra hook (TEAM-REVIEW finding 9). The wrapper's copy
        // (cmux_claude_build_standard_hook_settings) adds the same bytes on the same test.
        let environment = ProcessInfo.processInfo.environment
        if let seat = environment["TEAM_SEAT"], VmuxLedger.isSeatName(seat), environment["CMUX_TEAM_IDLE_GATE"] == "1" {
            hooks["Stop", default: []].insert(Self.claudeHookGroup(command: "\(hookCLI) team idle-gate", timeout: 5), at: 0)
        }
        hooks["SessionStart", default: []].append(inboxWait)
        hooks["Stop", default: []].append(inboxWait)
        hooks["StopFailure", default: []].append(inboxWait)
        hooks["UserPromptSubmit", default: []].append(Self.claudeHookGroup(
            command: "\(hookCLI) hooks claude inbox-drain 2>/dev/null || echo '{}'",
            timeout: 5
        ))
        // Team hooks (DESIGN.md §1, unit 4), in every session: a pane in no team answers `{}`
        // after one failed open (no text at PreCompact). SessionStart gives a helper its
        // protocol and the lead its plan and board; every lead prompt gets one plan line (lead
        // amendment A1); PreCompact prints the keep-line Claude adds to the compaction
        // instructions. Direct and synchronous: their stdout must reach the model.
        hooks["SessionStart", default: []].append(Self.claudeHookGroup(
            command: "\(hookCLI) team hook context 2>/dev/null || echo '{}'",
            timeout: 5
        ))
        hooks["UserPromptSubmit", default: []].append(Self.claudeHookGroup(
            command: "\(hookCLI) team hook prompt 2>/dev/null || echo '{}'",
            timeout: 5
        ))
        hooks["PreCompact"] = [Self.claudeHookGroup(
            command: "\(hookCLI) team hook keep 2>/dev/null || true",
            timeout: 5
        )]
        hooks["SubagentStop"] = [
            Self.claudeQueuedHookGroup(
                subcommand: "feed"
            ),
        ]
        hooks["PreToolUse"] = [
            Self.claudeHookGroup(
                matcher: "CronCreate",
                command: "\(hookCLI) hooks claude cron-create-guard",
                timeout: 5
            ),
            Self.claudeQueuedHookGroup(
                subcommand: "pre-tool-use"
            ),
        ]
        hooks["PostToolUse"] = [
            Self.claudeQueuedHookGroup(
                matcher: "PushNotification",
                subcommand: "push-notification"
            ),
        ]
        hooks["PermissionRequest"] = [
            Self.claudeHookGroup(
                command: "\(hookCLI) hooks feed --source claude",
                timeout: 125
            ),
        ]

        var settings: [String: Any] = [
            "preferredNotifChannel": "notifications_disabled",
            "hooks": hooks,
        ]
        // A team pane (a seat, or the lead found by its `by-pane` record) starts with Claude's
        // prompt suggestion off: its grey predicted prompt reads as a person's draft and held
        // the team's wakes (a live team, 6 Dec 2026). The wrapper's copy adds the same key on the
        // same test (cmux_team_pane).
        if VmuxTeamHook.isTeamPane(environment: environment) { settings["promptSuggestionEnabled"] = false }
        let data = try JSONSerialization.data(
            withJSONObject: settings,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        cliWriteStdout(data)
    }

    private static func claudeQueuedHookGroup(
        matcher: String = "",
        subcommand: String
    ) -> [String: Any] {
        // Wrapped sessions publish to their spool with shell builtins; the
        // CLI admission command is the fallback outside a live forwarder.
        let producer = AgentHookSpoolProducer(agent: "claude")
        return claudeHookGroup(
            matcher: matcher,
            command: producer.command(
                subcommand: subcommand,
                fallback: queuedAgentHookShellCommand(
                    agent: "claude",
                    subcommand: subcommand,
                    disableEnvironmentVariable: producer.disableEnvironmentKey
                )
            ),
            timeout: agentHookDeclaredTimeoutSeconds
        )
    }

    /// Claude doesn't enforce timeouts on background hooks; this bounds the
    /// wait hook anyway if a future version does.
    static let claudeInboxWaitTimeoutSeconds = 86_400

    private static func claudeHookGroup(
        matcher: String = "",
        command: String,
        timeout: Int,
        isAsync: Bool = false,
        isAsyncRewake: Bool = false
    ) -> [String: Any] {
        var hook: [String: Any] = [
            "type": "command",
            "command": command,
            "timeout": timeout,
        ]
        if isAsync {
            hook["async"] = true
        }
        if isAsyncRewake {
            hook["asyncRewake"] = true
        }
        return [
            "matcher": matcher,
            "hooks": [hook],
        ]
    }
}
