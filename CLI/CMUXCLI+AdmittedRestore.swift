import CMUXAgentLaunch
import Foundation

extension CMUXCLI {
    enum RestoreExecution {
        case invocation(AgentRestoreInvocation)
        case legacy(command: String, environment: [String: String])

        var invocation: AgentRestoreInvocation? {
            if case .invocation(let invocation) = self { return invocation }
            return nil
        }
    }

    /// Tells the user, on stderr, how this restore departs from the recorded
    /// launch, right before the agent replaces this process.
    func reportRestoreNotices(_ notices: [AgentRestoreNotice]) {
        for notice in notices {
            let message: String
            switch notice {
            case .routedLauncherUnavailable(let executable):
                message = String(
                    format: String(
                        localized: "cli.restore.notice.routedLauncherUnavailable",
                        defaultValue: "restore: this session was started through the routed launcher '%@', which is not on PATH. Resuming the agent directly instead."
                    ),
                    executable
                )
            }
            FileHandle.standardError.write(Data((message + "\n").utf8))
        }
    }

    /// Both legacy fallback branches enter the same admission and lease transaction.
    func legacyRestoreExecution(
        record: RestoreRecord,
        processEnvironment: [String: String],
        workingDirectory: String?
    ) throws -> RestoreExecution {
        if AgentRestorePlanner.allowsLegacyFallback(
            kind: record.kind, mode: AgentRestoreRequestMode(rawValue: record.mode)
        ), let command = record.legacyCommand {
            if record.kind != "codex" {
                return .legacy(command: command, environment: processEnvironment.merging(record.environment) { _, saved in saved })
            }
            if let mode = AgentRestoreRequestMode(rawValue: record.mode), mode != .resumeAgent {
                return .legacy(command: command, environment: processEnvironment.merging(record.environment) { _, saved in saved })
            }
            if record.mode == AgentRestoreRequestMode.resumeAgent.rawValue,
               let session = record.checkpointID,
               let legacy = CodexLegacyRestoreCommand(command: command, sessionID: session) {
                var environment = record.launchCommand?.environment ?? [:]
                environment.merge(record.environment) { _, saved in saved }
                environment.merge(legacy.environment) { _, inline in inline }
                let request = AgentRestoreRequest(
                    mode: .resumeAgent, kind: record.kind, checkpointID: session, source: record.source,
                    workingDirectory: workingDirectory, environment: environment,
                    launchCommand: AgentLaunchCommand(
                        launcher: "codex", executablePath: legacy.arguments.first, arguments: legacy.arguments,
                        workingDirectory: workingDirectory, environment: environment,
                        verificationHome: record.launchCommand?.verificationHome
                    ),
                    preparedArguments: legacy.arguments, observedPermissionMode: record.permissionMode
                )
                if let invocation = AgentRestorePlanner(executableFileResolver: AgentRestoreExecutableFileResolver())
                    .invocation(for: request, ambientEnvironment: processEnvironment) {
                    return .invocation(invocation)
                }
            }
        }
        throw loggedRestoreError(
            stage: "record.incomplete", detail: "mode=\(record.mode) kind=\(record.kind)",
            message: String(
                localized: "cli.restore.error.incompleteData",
                defaultValue: "restore: this session's saved restore data is not compatible. Start the agent again in this terminal."
            )
        )
    }

    // MARK: Removed team mode
    //
    // Vmux dropped team mode on 13 Nov 2026. Sessions saved while they were team seats still
    // carry the seat's environment and launch options; the helpers below strip them so such a
    // session restores or forks as an ordinary one. A session that never was a seat is untouched.

    /// The commands that existed only for team mode; each now answers `teamRemovedMessage`.
    static let teamCommandNames: Set<String> = ["tell", "hire", "step-end", "let-go", "bring-back", "resume-team"]

    /// The one-line answer of a removed team command, naming the ordinary pane commands.
    static let teamRemovedMessage = "Team mode is removed from Vmux. Use cmux new-split, send, send-key and read-screen."

    /// Whether an environment entry was given to a team seat only: seat guards and endpoints,
    /// the blanked brain path (it turned the session's memory off), the team marker and the
    /// computer-use block.
    static func isTeamLeftover(environmentKey key: String, value: String) -> Bool {
        if key.hasPrefix("CMUX_TEAM_") || key == "BRAIN_AGENT_TEAM" || key == "CMUX_TRACE_PATH_FIRST" { return true }
        if key == "BRAIN_HOME_FILE" { return value == "/dev/null" }
        return key == "CMUX_COMPUTER_USE_MCP_DISABLED"
    }

    /// Removes the launch options team mode added to a seat: the tool block list, the seat's
    /// plugin folder (its message endpoint), the team folder and settings file, and for Codex
    /// the seat's brain and permission profile. The person's own options, the resume id and the
    /// permission mode stay; `arguments[0]` (the program) and everything after `--` are kept.
    static func withoutTeamArguments(_ arguments: [String]) -> [String] {
        guard let program = arguments.first else { return arguments }
        var result = [program]
        var index = 1
        while index < arguments.count {
            let word = arguments[index]
            index += 1
            if word == "--" { result += arguments[(index - 1)...]; break }
            let pair = word.split(separator: "=", maxSplits: 1).map(String.init)
            let flag = pair.first ?? word
            let inline = pair.count == 2
            let value = inline ? pair[1] : (index < arguments.count ? arguments[index] : "")
            if flag == "--disallowedTools" {
                // The list is variadic: it runs to the next option.
                if !inline { while index < arguments.count, !arguments[index].hasPrefix("-") { index += 1 } }
                continue
            }
            let plugin = flag == "--plugin-dir" && (value.contains("/vmux-claude-") || value.contains("/vmux-codex-"))
            let folder = flag == "--add-dir" && (value.contains("/.team/") || value.contains("/team-folders/"))
            let settings = flag == "--settings" && value.contains("/team-folders/")
            let brain = flag == "--mcp-config" && value.contains("BRAIN_HOME_FILE")
            let config = ["-c", "--config"].contains(flag) && (value.contains("BRAIN_HOME_FILE")
                || value.hasPrefix("permissions.cmux-team-") || value.hasPrefix("default_permissions=\"cmux-team-"))
            if plugin || folder || settings || brain || config {
                if !inline, index < arguments.count { index += 1 }
                continue
            }
            result.append(word)
        }
        return result
    }

    /// Whether a saved argument (or a legacy command line) can only come from a team seat: a
    /// seat's endpoint or guard folder, the team's folder, or the block on the brain's tools
    /// (a seat started without its endpoint still carries that one).
    static func isTeamArgument(_ word: String) -> Bool {
        ["/vmux-claude-", "/vmux-codex-", "/vmux-guards-", "/team-folders/", "mcp__brain", "mcp__cmux-cua"].contains { word.contains($0) }
    }

    /// A restore or fork of a former team seat as an ordinary session: same program, same
    /// conversation, without the team environment and options.
    static func withoutTeamLeftovers(_ execution: RestoreExecution) -> RestoreExecution {
        switch execution {
        case .invocation(let invocation):
            let seat = invocation.environment.keys.contains { $0.hasPrefix("CMUX_TEAM_") }
                || invocation.arguments.contains { isTeamArgument($0) }
            guard seat else { return execution }
            return .invocation(AgentRestoreInvocation(
                arguments: withoutTeamArguments(invocation.arguments),
                workingDirectory: invocation.workingDirectory,
                environment: invocation.environment.filter { !isTeamLeftover(environmentKey: $0.key, value: $0.value) },
                preflightInvocations: invocation.preflightInvocations,
                codexResumeSessionID: invocation.codexResumeSessionID,
                notices: invocation.notices
            ))
        case .legacy(let command, let environment):
            // A legacy command line is replayed verbatim; only a former seat's environment changes.
            guard environment.keys.contains(where: { $0.hasPrefix("CMUX_TEAM_") }) || isTeamArgument(command) else { return execution }
            return .legacy(command: command, environment: environment.filter { !isTeamLeftover(environmentKey: $0.key, value: $0.value) })
        }
    }

    /// Claims ownership once and keeps the launch lease through either execution route.
    func runAdmittedRestore(
        execution: RestoreExecution,
        record: RestoreRecord,
        recordSessionID: String?,
        payload: [String: Any],
        bindingPayload: [String: Any]?,
        client: SocketClient,
        surfaceID: String,
        workspaceID: String?,
        effectiveWorkingDirectory: String?,
        workingDirectoryBeforeRestore: String
    ) throws {
        // A session saved as a team seat restarts as an ordinary session; the cleaned
        // execution is the one leased, admitted and run below.
        let execution = Self.withoutTeamLeftovers(execution)
        let invocation = execution.invocation
        let workingDirectory = effectiveWorkingDirectory ?? FileManager.default.currentDirectoryPath
        let launchLease = try invocation.flatMap {
            try acquireRestoreLaunchLease(
                record: record, invocation: $0, restorePayload: payload, client: client,
                workingDirectory: workingDirectory
            )
        }
        defer { launchLease?.release() }
        let codexHome = invocation.flatMap { invocation -> String? in
            guard record.kind == "codex",
                  !CodexRestoreAccount().usesRemoteProvider(arguments: invocation.arguments) else { return nil }
            return CodexRestoreAccount().home(
                environment: invocation.environment, workingDirectory: workingDirectory, fallbackHome: NSHomeDirectory()
            )
        }
        let claim = try requireRestoreLaunchAdmission(
            record: record, recordSessionID: recordSessionID, restorePayload: payload,
            client: client, effectiveCodexHome: codexHome
        )
        do {
            for preflight in invocation?.preflightInvocations ?? [] {
                try runRestorePreflight(preflight, appliedWorkingDirectory: effectiveWorkingDirectory)
            }
            if codexRestoreBindingRequiresClaim(record),
               !claimCodexRestoreBinding(
                   record: record, bindingPayload: bindingPayload,
                   surfaceID: surfaceID, client: client
               ) {
                releaseRestoreLaunchAdmission(claim, client: client)
                try handleRejectedCodexRestore(
                    .bindingChanged, record: record, bindingPayload: bindingPayload,
                    surfaceID: surfaceID,
                    workspaceID: workspaceID,
                    client: client, workingDirectoryBeforeRestore: workingDirectoryBeforeRestore
                )
                return
            }
            if let launchLease { try transferRestoreLaunchLease(launchLease) }
            switch execution {
            case .invocation(let invocation):
                client.close()
                reportRestoreNotices(invocation.notices)
                try execRestoreInvocation(invocation, appliedWorkingDirectory: effectiveWorkingDirectory, admittedScope: claim)
            case .legacy(let command, let environment):
                try execLegacyRestoreRecord(command, record: record, environment: environment, client: client)
            }
        } catch {
            releaseRestoreLaunchAdmission(claim, client: client)
            throw error
        }
    }
}
