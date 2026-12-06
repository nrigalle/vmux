import Foundation
import Testing
@testable import CmuxTrace

/// Exercises the real saved-record consumer with provider-shaped records and a scripted transport.
@Suite("Claude team delivery")
struct ClaudeTeamDeliveryTests {
    /// Acknowledgement alone cannot establish delivery, and reconciliation never dispatches again.
    @Test func acknowledgementNeedsSavedPluginRow() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(await fixture.adapter.submit(id: "abc", text: fixture.text, for: fixture.binding) == .pending)
        #expect(await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) == .pending)
        #expect(await fixture.rpc.submissions == 1)
        try fixture.save(origin: ["kind": "plugin", "name": "cmux-transport"])
        #expect(await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) == .sent)
        #expect(await fixture.rpc.submissions == 1)
    }

    /// An exact human envelope copy, a foreign plugin and asUser never satisfy a team receipt.
    @Test(arguments: [["kind": "human"], ["kind": "plugin", "name": "foreign"], ["kind": "plugin", "name": "cmux-transport", "asUser": "true"]])
    func originMustBeTransport(_ fields: [String: String]) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var origin: [String: Any] = fields
        if fields["asUser"] != nil { origin["asUser"] = true }
        try fixture.save(origin: origin)
        await fixture.rpc.end()
        guard case .notDelivered = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) else {
            Issue.record("Wrong origin became sent"); return
        }
        #expect(await fixture.rpc.submissions == 0)
    }

    /// Equal text with a different Vmux id cannot establish this delivery.
    @Test func exactDeliveryIDIsRequired() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.save(origin: ["kind": "plugin", "name": "cmux-transport"], text: fixture.text.replacingOccurrences(of: "#abc:", with: "#def:"))
        await fixture.rpc.end()
        guard case .notDelivered = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) else { Issue.record("Wrong id became sent"); return }
    }

    /// A readable completed transcript without this input is a visible failure, never replayed.
    @Test func endedWithoutInputIsNotDelivered() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Data("{\"type\":\"assistant\"}\n".utf8).write(to: fixture.binding.transcript)
        await fixture.rpc.end()
        guard case let .notDelivered(reason) = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) else { Issue.record("Missing input became sent"); return }
        #expect(reason.contains("turn ended"))
        #expect(await fixture.rpc.submissions == 0)
    }

    /// Missing records on restore show unknown without a second plugin submission.
    @Test func restoreWithoutTransportAttemptIsUnknown() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await fixture.rpc.forgetAttempt()
        guard case let .notDelivered(reason) = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) else { Issue.record("Restore invented sent"); return }
        #expect(reason.contains("unknown"))
        #expect(await fixture.rpc.submissions == 0)
    }

    /// A partial final JSONL row stays pending until the provider finishes its save.
    @Test func partialSavedRowIsNotAReceipt() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.save(origin: ["kind": "plugin", "name": "cmux-transport"])
        var data = try Data(contentsOf: fixture.binding.transcript); data.removeLast()
        try data.write(to: fixture.binding.transcript)
        #expect(await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) == .pending)
    }

    /// A foreign provider session cannot satisfy a valid plugin-origin receipt.
    @Test func recipientRecordIsBound() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.save(origin: ["kind": "plugin", "name": "cmux-transport"], session: UUID().uuidString)
        guard case .notDelivered = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding) else { Issue.record("Foreign session accepted"); return }
        #expect(await fixture.rpc.submissions == 0)
    }

    /// A caller cannot replace the saved seat binding even with an already-delivered row.
    @Test func changedSeatRefusesBeforeDispatch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let other = ClaudeTeamDelivery.Binding(team: UUID(), panel: fixture.binding.panel, session: fixture.binding.session, transcript: fixture.binding.transcript)
        guard case .notDelivered = await fixture.adapter.submit(id: "abc", text: fixture.text, for: other) else { Issue.record("Foreign seat accepted"); return }
        #expect(await fixture.rpc.submissions == 0)
    }

    /// A replaced transport session refuses rather than dispatching into the new conversation.
    @Test func transportBindingDriftRefuses() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await fixture.rpc.changeSession()
        guard case .notDelivered = await fixture.adapter.submit(id: "abc", text: fixture.text, for: fixture.binding) else { Issue.record("Stale binding dispatched"); return }
        #expect(await fixture.rpc.submissions == 0)
    }

    /// A cut after the bridge accepts input cannot cause a replay.
    @Test func connectionCutAfterAcceptanceNeverReplays() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await fixture.rpc.cutOnSubmit()
        _ = await fixture.adapter.submit(id: "abc", text: fixture.text, for: fixture.binding)
        _ = await fixture.adapter.reconcile(id: "abc", text: fixture.text, for: fixture.binding)
        #expect(await fixture.rpc.submissions == 1)
    }

    private struct Fixture {
        let folder: URL
        let binding: ClaudeTeamDelivery.Binding
        let rpc: RPC
        let adapter: ClaudeTeamDelivery
        let text = "From Lead #abc: prove it"

        /// Keeps every saved-record probe in a task-owned temporary directory.
        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let session = UUID().uuidString
            binding = .init(team: UUID(), panel: UUID(), session: session, transcript: folder.appendingPathComponent(session + ".jsonl"))
            rpc = RPC(binding)
            adapter = ClaudeTeamDelivery(binding: binding, rpc: rpc)
        }

        /// Writes the same provider framing captured from the supported transport API.
        func save(origin: [String: Any], text: String? = nil, session: String? = nil) throws {
            let row: [String: Any] = ["type": "user", "sessionId": session ?? binding.session, "origin": origin,
                "message": ["role": "user", "content": "The cmux-transport plugin sent a message:\n" + (text ?? self.text) + "\n\nThis is how Claude Code surfaces a prompt a plugin submits between turns."]]
            var data = try JSONSerialization.data(withJSONObject: row); data.append(10)
            try data.write(to: binding.transcript)
        }

        /// Removes only this fixture's private files.
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    private actor RPC: CodexTeamRPC {
        let binding: ClaudeTeamDelivery.Binding
        var submissions = 0
        var ended = false
        var pending: String? = "abc"
        var changed = false
        var cut = false
        init(_ binding: ClaudeTeamDelivery.Binding) { self.binding = binding }
        func end() { ended = true }
        func forgetAttempt() { pending = nil }
        func changeSession() { changed = true }
        func cutOnSubmit() { cut = true }
        /// Models only transport responses; saved origin is independently read from disk.
        func request(method: String, params: Data) async throws -> Data {
            if method == "submit" { submissions += 1; if cut { throw CocoaError(.fileReadUnknown) } }
            return try JSONSerialization.data(withJSONObject: ["ready": true, "team": binding.team.uuidString,
                "session": changed ? UUID().uuidString : binding.session, "record": binding.transcript.path,
                "pending": pending as Any? ?? NSNull(), "ended": ended, "active": !ended])
        }
    }
}
