import Foundation
import Testing
@testable import CmuxTrace

/// Checks provider-record receipts, approval holds and binding through the real adapter.
@Suite("Codex team delivery")
struct CodexTeamDeliveryTests {
    private let text = "From CTO #delivery123: Reply TEAM_OK."

    /// Creates one bound rollout and a protocol boundary that records every dispatched request.
    private func fixture(status: String = "idle", flags: [String] = []) throws -> (TestDirectory, CodexTeamDelivery.Binding, StubRPC, CodexTeamDelivery) {
        let directory = try TestDirectory()
        let binding = CodexTeamDelivery.Binding(team: UUID(), panel: UUID(), thread: "thread-one", rollout: directory.url.appendingPathComponent("rollout.jsonl"))
        let metadata: [String: Any] = ["type": "session_meta", "payload": ["id": binding.thread]]
        try (JSONSerialization.data(withJSONObject: metadata) + Data([10])).write(to: binding.rollout)
        let rpc = StubRPC(binding: binding, status: status, flags: flags)
        return (directory, binding, rpc, CodexTeamDelivery(binding: binding, rpc: rpc))
    }

    /// An acknowledgement cannot mark sent until the exact tool-origin input reaches disk.
    @Test func acknowledgementWaitsForSavedRecord() async throws {
        let (directory, binding, rpc, adapter) = try fixture(status: "active")
        _ = directory
        #expect(await adapter.submit(id: "delivery123", text: text, for: binding) == .pending)
        #expect(await rpc.methods() == ["thread/loaded/list", "thread/read", "turn/start"])
        #expect(await adapter.reconcile(id: "delivery123", text: text, for: binding) == .pending)
        try append(binding, kind: "function_call_output", namespace: "vmux", output: text)
        #expect(await adapter.reconcile(id: "delivery123", text: text, for: binding) == .sent)
        #expect(await rpc.methods().filter { $0 == "turn/start" }.count == 1)
    }

    /// Both provider dialog flags hold before dispatch and leave approvals unanswered.
    @Test(arguments: ["waitingOnApproval", "waitingOnUserInput"])
    func dialogsHold(flag: String) async throws {
        let (directory, binding, rpc, adapter) = try fixture(status: "active", flags: [flag])
        _ = directory
        #expect(try await adapter.isHeld(for: binding))
        #expect(await adapter.submit(id: "delivery123", text: text, for: binding) == .held)
        #expect(await rpc.methods() == ["thread/loaded/list", "thread/read", "thread/loaded/list", "thread/read"])
    }

    /// A human envelope copy and a foreign namespace cannot pass the provider receipt check.
    @Test func originIsNotInferredFromEnvelope() async throws {
        let (directory, binding, rpc, adapter) = try fixture()
        _ = directory
        try append(binding, kind: "message", namespace: "vmux", output: text)
        try append(binding, kind: "function_call_output", namespace: "other", output: text)
        try append(binding, kind: "function_call_output", namespace: "vmux", output: text.replacingOccurrences(of: "delivery123", with: "other"))
        guard case .notDelivered = await adapter.reconcile(id: "delivery123", text: text, for: binding) else { Issue.record("Unproved input counted as sent"); return }
        #expect(await rpc.methods() == ["thread/loaded/list", "thread/read"])
    }

    /// A cut restores by reading the record, without another provider dispatch.
    @Test func restoreAndMissingRecordNeverReplay() async throws {
        let (directory, binding, rpc, adapter) = try fixture()
        _ = directory
        guard case .notDelivered = await adapter.reconcile(id: "delivery123", text: text, for: binding) else { Issue.record("Absent input counted as sent"); return }
        try append(binding, kind: "function_call_output", namespace: "vmux", output: text)
        let restored = CodexTeamDelivery(binding: binding, rpc: rpc)
        #expect(await restored.reconcile(id: "delivery123", text: text, for: binding) == .sent)
        #expect(await rpc.methods().filter { $0 == "turn/start" }.isEmpty)
    }

    /// A changed panel binding is rejected even when the old rollout contains the message.
    @Test func staleRecipientCannotSend() async throws {
        let (directory, binding, rpc, adapter) = try fixture()
        _ = directory
        let changed = CodexTeamDelivery.Binding(team: binding.team, panel: UUID(), thread: binding.thread, rollout: binding.rollout)
        guard case .notDelivered = await adapter.submit(id: "delivery123", text: text, for: changed) else { Issue.record("Stale recipient accepted"); return }
        #expect(await rpc.methods().isEmpty)
    }

    /// A second loaded conversation cannot silently replace the terminal's bound recipient.
    @Test func anotherLoadedThreadRefusesDispatch() async throws {
        let (directory, binding, rpc, adapter) = try fixture(status: "active")
        _ = directory
        await rpc.setLoaded([binding.thread, "foreign-thread"])
        guard case .notDelivered = await adapter.submit(id: "delivery123", text: text, for: binding) else { Issue.record("Foreign loaded thread accepted"); return }
        #expect(await rpc.methods().filter { $0 == "turn/start" }.isEmpty)
    }

    /// The first active turn can acknowledge before it creates its rollout file.
    @Test func firstTurnWaitsForDelayedRollout() async throws {
        let (directory, binding, rpc, adapter) = try fixture(status: "active")
        _ = directory
        try FileManager.default.removeItem(at: binding.rollout)
        #expect(await adapter.submit(id: "delivery123", text: text, for: binding) == .pending)
        #expect(await adapter.reconcile(id: "delivery123", text: text, for: binding) == .pending)
        #expect(await rpc.methods().filter { $0 == "turn/start" }.count == 1)
    }

    /// A member's own helper threads do not block delivery to its bound root conversation.
    @Test func ownedHelperThreadsKeepDeliveryAvailable() async throws {
        let (directory, binding, rpc, adapter) = try fixture(status: "active")
        _ = directory
        await rpc.setLoaded([binding.thread, "helper-thread"])
        await rpc.setParent("helper-thread", parent: binding.thread)
        #expect(await adapter.submit(id: "delivery123", text: text, for: binding) == .pending)
        #expect(await rpc.methods().filter { $0 == "turn/start" }.count == 1)
    }

    /// A missing provider record is unknown, rather than proof that input never arrived.
    @Test func missingRecordIsUnknown() async throws {
        let (directory, binding, _, adapter) = try fixture()
        _ = directory
        try FileManager.default.removeItem(at: binding.rollout)
        guard case let .notDelivered(reason) = await adapter.reconcile(id: "delivery123", text: text, for: binding) else { Issue.record("Missing record counted as sent"); return }
        #expect(reason.contains("unknown"))
    }

    /// Malformed and unreadable provider records remain unknown instead of becoming sent.
    @Test func unreadableRecordIsUnknown() async throws {
        let (directory, binding, _, adapter) = try fixture()
        _ = directory
        try Data("not json\n".utf8).write(to: binding.rollout)
        guard case let .notDelivered(reason) = await adapter.reconcile(id: "delivery123", text: text, for: binding) else { Issue.record("Corrupt record counted as sent"); return }
        #expect(reason.contains("unknown"))
    }

    /// Writes a complete provider row, keeping tests independent of the adapter's parser.
    private func append(_ binding: CodexTeamDelivery.Binding, kind: String, namespace: String, output: String) throws {
        let row: [String: Any] = ["type": "response_item", "payload": ["type": kind, "namespace": namespace, "name": "team_message", "output": output]]
        let file = try FileHandle(forWritingTo: binding.rollout)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: JSONSerialization.data(withJSONObject: row) + Data([10]))
    }
}

/// Supplies provider status independently from the saved rollout and counts actual requests.
private actor StubRPC: CodexTeamRPC {
    let binding: CodexTeamDelivery.Binding
    let status: String
    let flags: [String]
    private var called: [String] = []
    private var loaded: [String]?
    private var parents: [String: String] = [:]

    /// Holds one immutable provider status for a focused test.
    init(binding: CodexTeamDelivery.Binding, status: String, flags: [String]) {
        self.binding = binding
        self.status = status
        self.flags = flags
    }

    /// Returns real protocol-shaped status without creating a fake persisted receipt.
    func request(method: String, params: Data) async throws -> Data {
        called.append(method)
        if method == "thread/loaded/list" {
            return try JSONSerialization.data(withJSONObject: ["data": loaded ?? [binding.thread]])
        }
        if method == "thread/read" {
            let request = try JSONSerialization.jsonObject(with: params) as! [String: Any]
            let id = request["threadId"] as! String
            if id != binding.thread {
                return try JSONSerialization.data(withJSONObject: ["thread": ["id": id, "parentThreadId": parents[id] as Any? ?? NSNull()]])
            }
            return try JSONSerialization.data(withJSONObject: ["thread": ["id": binding.thread, "path": binding.rollout.path,
                "status": ["type": status, "activeFlags": flags]]])
        }
        return Data("{\"turn\":{\"id\":\"turn-one\"}}".utf8)
    }

    /// Changes only server membership for a recipient-binding regression.
    func setLoaded(_ ids: [String]) { loaded = ids }

    /// Supplies a provider-owned helper relationship for the allowed-child control.
    func setParent(_ child: String, parent: String) { parents[child] = parent }

    /// Returns the requests for assertions about no replay and untouched approvals.
    func methods() -> [String] { called }
}
