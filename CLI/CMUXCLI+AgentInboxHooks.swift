import CMUXAgentLaunch
import Foundation

/// Agent inbox delivery through Claude, Codex, Kiro and agy (Antigravity) hook protocols.
extension CMUXCLI {
    // MARK: - Hooks

    /// Handles `hooks <claude|codex|kiro> inbox-*`. Returns false for any other
    /// hook subcommand. Every path fails open: a missing surface, a disabled
    /// integration or a socket error prints the agent's no-op answer. Kiro's
    /// no-op answer is empty output, because Kiro adds a prompt-submit hook's
    /// stdout to the model context.
    func runAgentInboxHookIfMatched(
        agent: String,
        commandArgs: [String],
        client: SocketClient
    ) throws -> Bool {
        guard let subcommand = commandArgs.first?.lowercased(),
              subcommand.hasPrefix("inbox-") else { return false }
        let env = ProcessInfo.processInfo.environment
        let input = Self.agentInboxHookInput()
        let disabledKey = "CMUX_\(agent.uppercased())_HOOKS_DISABLED"
        let kiroPID = agent == "kiro" ? kiroCLIAncestorPID() : nil
        // Headless `claude -p`, `codex exec` and `kiro-cli chat --no-interactive`
        // runs share the pane's surface id with the interactive session there;
        // they must not claim its messages.
        let headlessKey: String? = switch agent {
        case "claude": "CMUX_CLAUDE_HEADLESS"
        case "codex": "CMUX_CODEX_HEADLESS"
        case "antigravity": "CMUX_ANTIGRAVITY_HEADLESS"
        default: nil
        }
        let headless = headlessKey.map { env[$0] == "1" } ?? (agent == "kiro" && kiroHookIsHeadlessOrNested())
        guard let surfaceId = env["CMUX_SURFACE_ID"], !surfaceId.isEmpty, env[disabledKey] != "1", !headless else {
            if subcommand != "inbox-wait", agent != "kiro" { print("{}") }
            return true
        }
        if agent == "kiro" {
            guard let kiroPID,
                  kiroHookMatchesActiveSurface(surfaceId: surfaceId, pid: kiroPID, client: client) else {
                return true
            }
        }
        switch (agent, subcommand) {
        case ("kiro", "inbox-drain"):
            // Kiro adds this stdout to the context of the prompt just sent.
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "kiro.prompt-submit",
                markDeliveredRead: false,
                agentPID: kiroPID,
                client: client
            )
            if !text.isEmpty { print(text) }
        case ("kiro", "inbox-stop"):
            // Kiro Stop: `decision: block` starts another turn with the reason.
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "kiro.stop",
                markDeliveredRead: true,
                agentPID: kiroPID,
                client: client
            )
            if !text.isEmpty { print(Self.agentInboxStopOutput(text: text)) }
        case ("kiro", _):
            break
        case ("claude", "inbox-wait"):
            runClaudeInboxWait(surfaceId: surfaceId, input: input, client: client, env: env)
        case ("antigravity", "inbox-drain"):
            // Team unit 8. agy's PreInvocation fires before every model call: pending messages
            // ride the next one as an injected system message (each is claimed once); a lead's
            // plan line (A1) rides only the first call of a turn.
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "agy.prompt-submit",
                markDeliveredRead: false,
                agentPID: nil,
                client: client
            )
            let plan = VmuxTeamKind.agyFirstInvocation(input) ? Self.vmuxTeamLeadPlanLine() : nil
            let joined = [plan, text.isEmpty ? nil : text].compactMap { $0 }.joined(separator: "\n\n")
            print(joined.isEmpty ? "{}" : VmuxTeamKind.agyInject(joined) ?? "{}")
        case ("antigravity", "inbox-stop"):
            // agy's Stop: messages that came during the turn keep it going (`continue` with
            // them as the reason) instead of leaving them for a nudge; earlier deliveries are
            // read now that a turn took them.
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "agy.stop",
                markDeliveredRead: true,
                agentPID: nil,
                client: client
            )
            print(text.isEmpty ? "{}" : VmuxTeamKind.agyContinue(text) ?? "{}")
        case (_, "inbox-drain"):
            // UserPromptSubmit: attach pending messages to the prompt the
            // human just sent. A Codex lead also gets its plan line here
            // (A1; Claude gets it from its own team prompt hook).
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "\(agent).prompt-submit",
                markDeliveredRead: false,
                agentPID: nil,
                client: client
            )
            let plan = agent == "codex" ? Self.vmuxTeamLeadPlanLine() : nil
            print(Self.agentInboxPromptSubmitOutput(text: [plan, text.isEmpty ? nil : text].compactMap { $0 }.joined(separator: "\n\n")))
        case ("codex", "inbox-stop"):
            // Codex Stop: continue the turn with pending messages instead of
            // going idle. Codex can't be woken once idle.
            let text = Self.agentInboxClaim(
                surfaceId: surfaceId,
                via: "codex.stop",
                markDeliveredRead: true,
                agentPID: nil,
                client: client
            )
            print(Self.agentInboxStopOutput(text: text))
        default:
            print("{}")
        }
        fflush(stdout)
        return true
    }

    /// Confirms that a live Kiro process still resolves to the hook's surface.
    /// The surface id is inherited by child processes, so it is not sufficient
    /// on its own to identify the active Kiro session.
    private func kiroHookMatchesActiveSurface(
        surfaceId: String,
        pid: Int,
        client: SocketClient
    ) -> Bool {
        guard let result = try? client.sendV2(
            method: "agent.resolve_delivery_target",
            params: ["pid": pid, "pid_resolution": "corroborated"],
            responseTimeout: 1
        ),
        let resolvedSurface = result["surface_id"] as? String,
        let resolvedUUID = UUID(uuidString: resolvedSurface),
        let surfaceUUID = UUID(uuidString: surfaceId),
        resolvedUUID == surfaceUUID else {
            return false
        }
        return true
    }

    private static func agentInboxClaim(
        surfaceId: String,
        via: String,
        markDeliveredRead: Bool,
        agentPID: Int?,
        client: SocketClient
    ) -> String {
        var params: [String: Any] = [
            "surface_id": surfaceId,
            "via": via,
            "mark_delivered_read": markDeliveredRead,
        ]
        if let agentPID {
            params["agent_pid"] = agentPID
        }
        guard let payload = try? client.sendV2(
            method: "agent.message.claim",
            params: params,
            responseTimeout: 3
        ) else { return "" }
        return payload["text"] as? String ?? ""
    }

    static func agentInboxPromptSubmitOutput(text: String) -> String {
        guard !text.isEmpty else { return "{}" }
        return agentInboxJSON([
            "hookSpecificOutput": [
                "hookEventName": "UserPromptSubmit",
                "additionalContext": text,
            ],
        ])
    }

    static func agentInboxStopOutput(text: String) -> String {
        guard !text.isEmpty else { return "{}" }
        return agentInboxJSON(["decision": "block", "reason": text])
    }

    private static func agentInboxJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }

    /// Reads the hook's stdin JSON, bounded to 1 MiB.
    private static func agentInboxHookInput() -> [String: Any] {
        var data = Data()
        let handle = FileHandle.standardInput
        while data.count < 1_048_576 {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
