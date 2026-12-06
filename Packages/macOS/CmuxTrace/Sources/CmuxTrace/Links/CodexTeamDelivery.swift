public import Foundation

/// Sends non-human team inputs to one bound app-server and reconciles saved provider records.
/// The caller owns the durable queue and marks an attempt before calling `submit` once.
public actor CodexTeamDelivery {
    /// One saved seat binding. A replacement terminal must construct a new adapter.
    public struct Binding: Sendable, Equatable {
        /// The durable team that owns this seat.
        public let team: UUID
        /// The current terminal, replaced on bring-back.
        public let panel: UUID
        /// The member conversation on this server; its helper descendants keep their own ids.
        public let thread: String
        /// The provider-owned saved JSONL record, never a Vmux receipt file.
        public let rollout: URL

        /// Binds delivery to the provider conversation already running in this terminal.
        public init(team: UUID, panel: UUID, thread: String, rollout: URL) {
            self.team = team
            self.panel = panel
            self.thread = thread
            self.rollout = rollout
        }
    }

    /// A provider observation mapped by the caller onto its existing queue states.
    public enum Outcome: Sendable, Equatable {
        /// Nothing was dispatched because a person must answer first.
        case held
        /// Dispatched once; the saved provider record does not establish an outcome yet.
        case pending
        /// The exact Vmux input is present in the saved rollout.
        case sent
        /// Delivery ended or cannot be established; never resubmit this attempt.
        case notDelivered(String)
    }

    /// The immutable seat and provider identity checked by every send.
    public nonisolated let binding: Binding
    private let rpc: (any CodexTeamRPC)?

    /// Creates a bound adapter; nil RPC permits saved-record reconciliation only.
    /// - Parameters:
    ///   - binding: The existing seat and provider record identity.
    ///   - rpc: The checked launch connection, or nil for recovery after exit or restore.
    public init(binding: Binding, rpc: (any CodexTeamRPC)? = nil) {
        self.binding = binding
        self.rpc = rpc
    }

    /// Binds only the sole loaded thread on a newly registered seat endpoint.
    public static func connect(team: UUID, panel: UUID, thread expected: String?, endpoint: URL, event: @escaping @Sendable (Data) -> Void = { _ in }) async throws -> CodexTeamDelivery {
        let socket = CodexTeamSocket(endpoint: endpoint, event: event)
        let listing = try await socket.request(method: "thread/loaded/list", params: Data("{}".utf8))
        guard let object = try JSONSerialization.jsonObject(with: listing) as? [String: Any],
              let ids = object["data"] as? [String],
              let selected = expected ?? (ids.count == 1 ? ids.first : nil), ids.contains(selected) else { throw Failure.binding }
        let params = try JSONSerialization.data(withJSONObject: ["threadId": selected, "includeTurns": false])
        let data = try await socket.request(method: "thread/read", params: params)
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let thread = response["thread"] as? [String: Any], thread["id"] as? String == selected,
              let path = thread["path"] as? String, path.hasPrefix("/") else { throw Failure.binding }
        return CodexTeamDelivery(binding: Binding(team: team, panel: panel, thread: selected, rollout: URL(fileURLWithPath: path)), rpc: socket)
    }

    /// Checks current approval flags without changing approvals or starting a turn.
    public func isHeld(for expected: Binding) async throws -> Bool {
        let thread = try await readThread(expected)
        return Self.held(thread)
    }

    /// Submits exactly once after the app saves its attempt, holding if a dialog opened meanwhile.
    public func submit(id: String, text: String, for expected: Binding) async -> Outcome {
        do {
            let thread = try await readThread(expected)
            if Self.held(thread) { return .held }
            if try containsSaved(id: id, text: text, allowMissing: true) { return .sent }
            guard let rpc else { throw Failure.binding }
            let params: [String: Any] = ["threadId": binding.thread, "input": [],
                "toolOutput": ["namespace": "vmux", "name": "team_message", "output": text]]
            _ = try await rpc.request(method: "turn/start", params: JSONSerialization.data(withJSONObject: params))
            // An acknowledgement is not a delivery receipt. Approval/Escape can discard it.
            return try containsSaved(id: id, text: text, allowMissing: true) ? .sent : .pending
        } catch {
            // The request may have crossed the connection before it broke. No replay is safe.
            return await reconcile(id: id, text: text, for: expected)
        }
    }

    /// Reads the saved rollout after an attempt, including after app restore, without dispatching.
    public func reconcile(id: String, text: String, for expected: Binding) async -> Outcome {
        guard expected == binding else { return .notDelivered(String(localized: "trace.team.delivery.binding", defaultValue: "Recipient binding changed; not retried.")) }
        do {
            if try containsSaved(id: id, text: text, allowMissing: true) { return .sent }
            let thread = try await readThread(expected)
            let active = (thread["status"] as? [String: Any])?["type"] as? String == "active"
            // A running first turn can create its rollout after acknowledging the input.
            if try containsSaved(id: id, text: text, allowMissing: active) { return .sent }
            if active { return .pending }
            return .notDelivered(String(localized: "trace.team.delivery.absent", defaultValue: "The turn ended without this message in its saved record; not retried."))
        } catch {
            return .notDelivered(String(localized: "trace.team.delivery.unknown", defaultValue: "Outcome unknown; not retried. The provider record or connection is unreadable."))
        }
    }

    /// Requires the same thread on every request; a foreign or stale endpoint fails closed.
    private func readThread(_ expected: Binding) async throws -> [String: Any] {
        guard expected == binding, let rpc else { throw Failure.binding }
        let listing = try await rpc.request(method: "thread/loaded/list", params: Data("{}".utf8))
        guard let loaded = try JSONSerialization.jsonObject(with: listing) as? [String: Any],
              let ids = loaded["data"] as? [String], ids.contains(binding.thread) else { throw Failure.binding }
        var parents: [String: String] = [:]
        for candidate in ids where candidate != binding.thread {
            var current = candidate
            var visited: Set<String> = []
            while current != binding.thread {
                guard visited.insert(current).inserted else { throw Failure.binding }
                if let parent = parents[current] { current = parent; continue }
                let params = try JSONSerialization.data(withJSONObject: ["threadId": current, "includeTurns": false])
                let data = try await rpc.request(method: "thread/read", params: params)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let thread = object["thread"] as? [String: Any], thread["id"] as? String == current else { throw Failure.binding }
                // Native title generation is an ephemeral provider task, never another recipient.
                if thread["ephemeral"] as? Bool == true, thread["threadSource"] as? String == "thread_title", thread["path"] is NSNull {
                    current = binding.thread
                    continue
                }
                guard let parent = thread["parentThreadId"] as? String else { throw Failure.binding }
                parents[current] = parent
                current = parent
            }
        }
        let params = try JSONSerialization.data(withJSONObject: ["threadId": binding.thread, "includeTurns": false])
        let data = try await rpc.request(method: "thread/read", params: params)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let thread = object["thread"] as? [String: Any], thread["id"] as? String == binding.thread,
              let path = thread["path"] as? String,
              URL(fileURLWithPath: path).resolvingSymlinksInPath() == binding.rollout.resolvingSymlinksInPath()
        else { throw Failure.binding }
        return thread
    }

    /// Accepts only provider tool-origin rows carrying this exact delivery id and output.
    private func containsSaved(id: String, text: String, allowMissing: Bool = false) throws -> Bool {
        guard text.contains("#" + id + ":") else { throw Failure.identity }
        guard FileManager.default.fileExists(atPath: binding.rollout.path) else {
            if allowMissing { return false }
            throw Failure.record
        }
        let input = try FileHandle(forReadingFrom: binding.rollout)
        defer { try? input.close() }
        var buffer = Data()
        var checkedSession = false
        while let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                guard let row = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let payload = row["payload"] as? [String: Any] else { throw Failure.record }
                if row["type"] as? String == "session_meta" {
                    guard payload["id"] as? String == binding.thread else { throw Failure.binding }
                    checkedSession = true
                }
                if checkedSession, row["type"] as? String == "response_item",
                   payload["type"] as? String == "function_call_output", payload["namespace"] as? String == "vmux",
                   payload["name"] as? String == "team_message", Self.output(payload["output"]) == text { return true }
            }
            // A corrupt record must not consume unbounded app memory.
            if buffer.count > 16 * 1_024 * 1_024 { throw Failure.record }
        }
        guard checkedSession || allowMissing else { throw Failure.record }
        return false
    }

    /// Reads the provider's string or content-array tool output without matching human text.
    private static func output(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        guard let items = value as? [[String: Any]], items.allSatisfy({ $0["type"] as? String == "input_text" }) else { return nil }
        return items.compactMap { $0["text"] as? String }.joined()
    }

    /// Treats malformed status as held rather than risking a response to an unseen question.
    private static func held(_ thread: [String: Any]) -> Bool {
        guard let status = thread["status"] as? [String: Any], let type = status["type"] as? String else { return true }
        if type == "idle" { return false }
        guard type == "active", let flags = status["activeFlags"] as? [String] else { return true }
        return flags.contains("waitingOnApproval") || flags.contains("waitingOnUserInput")
    }

    private enum Failure: Error { case binding, identity, record }
}
