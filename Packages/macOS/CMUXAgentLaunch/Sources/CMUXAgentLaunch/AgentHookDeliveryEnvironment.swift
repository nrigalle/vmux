import Foundation

/// Builds the environment of one app-spawned hook delivery process.
///
/// The app replays every admitted hook through its bundled CLI. That CLI and
/// every process it detaches (the Codex transcript monitor, the settled-stop
/// retry) inherit this environment and nothing else, so it is the only place
/// where the app's own process settings can reach them.
public struct AgentHookDeliveryEnvironment: Sendable {
    /// Dead-letter file override read by the CLI's journal emitter.
    public static let deadLetterPathKey = "CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"
    /// Local capture time, supplied by the hook producer or direct CLI invocation.
    /// The app queue fills it in for reports from older clients.
    public static let admissionTimestampKey = "CMUX_AGENT_HOOK_ADMITTED_AT_MS"
    /// Hook session, ledger and monitor-lease store override read by the CLI.
    public static let hookStateDirectoryKey = "CMUX_AGENT_HOOK_STATE_DIR"

    /// App-instance state overrides the delivery CLI reads. An isolated tagged
    /// app sets them so replayed hooks never write the user's real
    /// `~/.cmuxterm`. A local event's own value for the same key still wins;
    /// a relay event's value (a remote path) never crosses.
    public static let isolationKeys: [String] = [deadLetterPathKey, hookStateDirectoryKey]

    /// App-process variables a delivery inherits verbatim.
    public static let ambientKeys: [String] = [
        "HOME", "LANG", "LC_ALL", "LC_CTYPE", "LOGNAME", "PATH", "SHELL", "TMPDIR", "USER",
        "CMUX_BUNDLE_ID", "CMUX_CLI_SENTRY_DISABLED", "CMUX_SOCKET_PASSWORD", "CMUX_TAG",
    ] + isolationKeys

    /// Event variables a relay-backed delivery keeps. Remote paths, launch
    /// argv, proxy settings and PIDs describe the remote host; replaying them
    /// through the local CLI could probe an unrelated local process or write a
    /// same-named local path. Only alias-rewritten routing and explicit
    /// notification/subagent policy bits cross.
    public static let relayEventKeys: Set<String> = [
        "CMUX_AGENT_HOOK_SUPPRESS_VISIBLE_MUTATIONS",
        "CMUX_AGENT_MANAGED_SUBAGENT",
        "CMUX_SUPPRESS_SUBAGENT_NOTIFICATIONS",
        "CMUX_SURFACE_ID",
        "CMUX_WORKSPACE_ID",
    ]

    /// Creates the stateless environment builder.
    public init() {}

    /// Returns the complete environment for one delivery process.
    ///
    /// - Parameters:
    ///   - ambient: The app process's own environment.
    ///   - event: The environment admitted with the hook event.
    ///   - relayBacked: Whether the event came through a remote relay.
    ///   - socketPath: The control socket the delivery must use.
    ///   - executablePath: The bundled CLI that runs the delivery.
    ///   - bundleIdentifier: The app bundle id, scoping relay hook state.
    ///   - socketAuthentication: The socket capability the app issues to the
    ///     processes it starts, exactly as it exports one into its terminals.
    /// - Returns: Ambient keys, then the event's keys (event values win), then
    ///   the fixed delivery keys and the app-issued socket authentication.
    public func environment(
        ambient: [String: String],
        event: [String: String],
        relayBacked: Bool,
        socketPath: String,
        executablePath: String,
        bundleIdentifier: String?,
        socketAuthentication: [String: String] = [:]
    ) -> [String: String] {
        var environment: [String: String] = [:]
        for key in Self.ambientKeys {
            environment[key] = ambient[key]
        }
        let deliveredEvent = relayBacked
            ? event.filter { Self.relayEventKeys.contains($0.key) }
            : event
        environment.merge(deliveredEvent, uniquingKeysWith: { _, eventValue in eventValue })
        environment["CMUX_SOCKET_PATH"] = socketPath
        environment["CMUX_BUNDLED_CLI_PATH"] = executablePath
        environment["CMUX_AGENT_HOOK_DELIVERY_PROCESS_GROUP"] = "1"
        if relayBacked {
            environment["CMUX_AGENT_HOOK_RELAY_ORIGIN"] = "1"
            environment[AgentHookDeliveryPolicy.routeSnapshotEnvironmentKey] = "1"
            environment["CMUX_AGENT_HOOK_STATE_DIR"] = relayStateDirectory(
                ambient: ambient,
                event: event,
                bundleIdentifier: bundleIdentifier
            )
        } else {
            environment.removeValue(forKey: "CMUX_AGENT_HOOK_RELAY_ORIGIN")
        }
        environment["CMUXTERM_CLI_RESPONSE_TIMEOUT_SEC"] = "12"
        // Last, so no event value can replace the app's own credential. The
        // delivery CLI is admitted by ancestry; the processes it detaches are
        // reparented to launchd and are admitted only by presenting this.
        environment.merge(socketAuthentication, uniquingKeysWith: { _, issued in issued })
        return environment
    }

    /// Remote hooks keep enough local state to order their own lifecycle, but
    /// that state must never merge with host-local sessions that happen to use
    /// the same agent session identifier. Scope it by app and rewritten local
    /// route so separate remote workspaces cannot collide with each other.
    /// The root is the app's hook-state override when set, else `~/.cmuxterm`.
    func relayStateDirectory(
        ambient: [String: String],
        event: [String: String],
        bundleIdentifier: String?
    ) -> String {
        let homePath = ambient["HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let appScope = Self.safePathComponent(
            ambient["CMUX_BUNDLE_ID"] ?? bundleIdentifier ?? "com.cmuxterm.app"
        )
        let routeScope = Self.safePathComponent(
            event["CMUX_WORKSPACE_ID"] ?? event["CMUX_SURFACE_ID"] ?? "unrouted"
        )
        let stateRoot = ambient[Self.hookStateDirectoryKey]
            .flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            ?? URL(fileURLWithPath: homePath, isDirectory: true)
                .appendingPathComponent(".cmuxterm", isDirectory: true)
        return stateRoot
            .appendingPathComponent("relay-hook-state", isDirectory: true)
            .appendingPathComponent(appScope, isDirectory: true)
            .appendingPathComponent(routeScope, isDirectory: true)
            .path
    }

    /// Reduces an identifier to one bounded, traversal-free path component.
    static func safePathComponent(_ rawValue: String) -> String {
        let sanitized = rawValue.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "_",
            options: .regularExpression
        )
        let bounded = String(sanitized.prefix(128))
        guard !bounded.isEmpty, bounded != ".", bounded != ".." else {
            return "unknown"
        }
        return bounded
    }
}
