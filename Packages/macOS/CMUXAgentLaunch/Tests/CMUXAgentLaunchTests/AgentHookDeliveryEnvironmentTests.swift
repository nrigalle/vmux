import Testing
@testable import CMUXAgentLaunch

/// The delivery environment is everything an app-replayed hook (and each
/// process it detaches) can see of the app, so an isolated tagged app's
/// state overrides must survive it.
@Suite("AgentHookDeliveryEnvironment")
struct AgentHookDeliveryEnvironmentTests {
    private let builder = AgentHookDeliveryEnvironment()
    private let isolatedApp = [
        "HOME": "/Users/tester",
        "CMUX_BUNDLE_ID": "com.cmuxterm.app.debug.isolated",
        "CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH": "/tmp/isolated/dead-letter.jsonl",
        "CMUX_AGENT_HOOK_STATE_DIR": "/tmp/isolated/hook-state",
    ]
    private let localEvent = [
        "CMUX_SURFACE_ID": "8F7C2D1A-0000-4000-8000-000000000001",
        "CMUX_WORKSPACE_ID": "8F7C2D1A-0000-4000-8000-000000000002",
    ]

    private func deliver(
        ambient: [String: String],
        event: [String: String],
        relayBacked: Bool,
        socketAuthentication: [String: String] = [:]
    ) -> [String: String] {
        builder.environment(
            ambient: ambient,
            event: event,
            relayBacked: relayBacked,
            socketPath: "/tmp/isolated/cmux.sock",
            executablePath: "/Applications/Isolated.app/Contents/Resources/bin/cmux",
            bundleIdentifier: "com.cmuxterm.app.debug.isolated",
            socketAuthentication: socketAuthentication
        )
    }

    /// The delivery CLI's transcript monitor and settled-stop retry outlive
    /// it and are reparented to launchd; only an inherited capability keeps
    /// their socket commands admitted under cmuxOnly.
    @Test("A replay carries the app-issued socket capability; an event cannot replace it")
    func appIssuedSocketCapabilityReachesEveryReplay() {
        let issued = ["CMUX_SOCKET_CAPABILITY": "v1.app-issued.signature"]
        var event = localEvent
        event["CMUX_SOCKET_CAPABILITY"] = "v1.hook-supplied.signature"
        for relayBacked in [false, true] {
            let environment = deliver(
                ambient: isolatedApp,
                event: event,
                relayBacked: relayBacked,
                socketAuthentication: issued
            )
            #expect(
                environment["CMUX_SOCKET_CAPABILITY"] == "v1.app-issued.signature",
                "relayBacked=\(relayBacked): a reparented hook child would be denied"
            )
        }
        // Control: without an issued capability the builder adds none.
        #expect(deliver(ambient: isolatedApp, event: localEvent, relayBacked: false)["CMUX_SOCKET_CAPABILITY"] == nil)
    }

    @Test("A replayed hook keeps the app's dead-letter override")
    func appDeadLetterOverrideReachesLocalAndRelayDeliveries() {
        for relayBacked in [false, true] {
            let environment = deliver(ambient: isolatedApp, event: localEvent, relayBacked: relayBacked)
            #expect(
                environment["CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"] == "/tmp/isolated/dead-letter.jsonl",
                "relayBacked=\(relayBacked): the delivery CLI would write dead letters to ~/.cmuxterm"
            )
        }
    }

    @Test("A local hook's own dead-letter path wins; a relay's remote path never crosses")
    func eventDeadLetterPathPrecedence() {
        var event = localEvent
        event["CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"] = "/tmp/hook-own/dead-letter.jsonl"
        let local = deliver(ambient: isolatedApp, event: event, relayBacked: false)
        #expect(local["CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"] == "/tmp/hook-own/dead-letter.jsonl")
        let relay = deliver(ambient: isolatedApp, event: event, relayBacked: true)
        #expect(relay["CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"] == "/tmp/isolated/dead-letter.jsonl")
    }

    @Test("Hook state stays under the app's override when the event carries none")
    func appHookStateOverrideIsTheFallback() {
        let local = deliver(ambient: isolatedApp, event: localEvent, relayBacked: false)
        #expect(local["CMUX_AGENT_HOOK_STATE_DIR"] == "/tmp/isolated/hook-state")

        var event = localEvent
        event["CMUX_AGENT_HOOK_STATE_DIR"] = "/tmp/hook-own/state"
        let explicit = deliver(ambient: isolatedApp, event: event, relayBacked: false)
        #expect(explicit["CMUX_AGENT_HOOK_STATE_DIR"] == "/tmp/hook-own/state")

        let relay = deliver(ambient: isolatedApp, event: localEvent, relayBacked: true)
        let relayState = relay["CMUX_AGENT_HOOK_STATE_DIR"] ?? ""
        #expect(
            relayState.hasPrefix("/tmp/isolated/hook-state/relay-hook-state/"),
            "relay hook state must not land in the real ~/.cmuxterm: \(relayState)"
        )
    }

    @Test("Without overrides the CLI defaults are untouched")
    func noOverrideAddsNoKeys() {
        let plainApp = ["HOME": "/Users/tester"]
        let local = deliver(ambient: plainApp, event: localEvent, relayBacked: false)
        #expect(local["CMUX_AGENT_JOURNAL_DEAD_LETTER_PATH"] == nil)
        #expect(local["CMUX_AGENT_HOOK_STATE_DIR"] == nil)
        let relay = deliver(ambient: plainApp, event: localEvent, relayBacked: true)
        #expect(relay["CMUX_AGENT_HOOK_STATE_DIR"]?.hasPrefix("/Users/tester/.cmuxterm/relay-hook-state/") == true)
        #expect(relay["CMUX_AGENT_HOOK_RELAY_ORIGIN"] == "1")
        #expect(local["CMUX_AGENT_HOOK_RELAY_ORIGIN"] == nil)
    }
}
