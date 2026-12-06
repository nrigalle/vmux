public import Foundation

/// Delivers through one Claude transport and accepts only its saved plugin-origin row as sent.
public actor ClaudeTeamDelivery {
    /// Immutable recipient identity obtained from the launch-loaded transport.
    public struct Binding: Sendable, Equatable {
        /// The owning team.
        public let team: UUID
        /// The app terminal for this seat.
        public let panel: UUID
        /// The actual provider conversation reported by the loaded plugin.
        public let session: String
        /// The provider-owned transcript, not a Vmux receipt.
        public let transcript: URL

        /// Creates a binding that every submit and reconciliation must retain.
        public init(team: UUID, panel: UUID, session: String, transcript: URL) {
            self.team = team
            self.panel = panel
            self.session = session
            self.transcript = transcript
        }
    }

    /// Outcomes use the same existing queue states as the Codex adapter.
    public typealias Outcome = CodexTeamDelivery.Outcome
    /// The seat identity checked on every operation.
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

    /// Requires a loaded plugin and binds it to the expected provider session when known.
    public static func connect(team: UUID, panel: UUID, session: String?, endpoint: URL) async throws -> ClaudeTeamDelivery {
        let rpc = ClaudeTeamSocket(endpoint: endpoint)
        let params: [String: Any] = ["team": team.uuidString, "session": session as Any? ?? NSNull()]
        let data = try await rpc.request(method: "status", params: JSONSerialization.data(withJSONObject: params))
        guard let status = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              status["ready"] as? Bool == true, status["team"] as? String == team.uuidString,
              let actual = status["session"] as? String, UUID(uuidString: actual) != nil,
              session == nil || session == actual,
              let path = status["record"] as? String, path.hasPrefix("/"),
              URL(fileURLWithPath: path).lastPathComponent == actual + ".jsonl" else { throw Failure.binding }
        return ClaudeTeamDelivery(binding: Binding(team: team, panel: panel, session: actual, transcript: URL(fileURLWithPath: path)), rpc: rpc)
    }

    /// Dispatches once after the app has durably saved the attempt; acknowledgement is not sent.
    public func submit(id: String, text: String, for expected: Binding) async -> Outcome {
        do {
            _ = try await status(expected)
            guard let rpc else { throw Failure.binding }
            if try containsSaved(id: id, text: text, allowMissing: true) { return .sent }
            let params: [String: Any] = ["team": binding.team.uuidString, "session": binding.session, "id": id, "text": text]
            _ = try await rpc.request(method: "submit", params: JSONSerialization.data(withJSONObject: params))
            return try containsSaved(id: id, text: text, allowMissing: true) ? .sent : .pending
        } catch { return await reconcile(id: id, text: text, for: expected) }
    }

    /// Reconciles saved plugin origin by Vmux id, including after restore, without submitting.
    public func reconcile(id: String, text: String, for expected: Binding) async -> Outcome {
        guard expected == binding else { return .notDelivered(Self.bindingReason) }
        do {
            if try containsSaved(id: id, text: text, allowMissing: true) { return .sent }
            let state = try await status(expected)
            guard state["pending"] as? String == id else { throw Failure.record }
            if state["dropped"] as? Bool == true || state["ended"] as? Bool == true {
                _ = try containsSaved(id: id, text: text)
                return .notDelivered(String(localized: "trace.team.delivery.absent", defaultValue: "The turn ended without this message in its saved record; not retried."))
            }
            return .pending
        } catch {
            return .notDelivered(String(localized: "trace.team.delivery.unknown", defaultValue: "Outcome unknown; not retried. The provider record or connection is unreadable."))
        }
    }

    /// Rejects a replacement session or transcript before any new machine input is dispatched.
    private func status(_ expected: Binding) async throws -> [String: Any] {
        guard expected == binding, let rpc else { throw Failure.binding }
        let params = try JSONSerialization.data(withJSONObject: ["team": binding.team.uuidString, "session": binding.session])
        let data = try await rpc.request(method: "status", params: params)
        guard let state = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              state["ready"] as? Bool == true, state["team"] as? String == binding.team.uuidString,
              state["session"] as? String == binding.session, state["record"] as? String == binding.transcript.path else { throw Failure.binding }
        return state
    }

    /// Matches only a complete saved user row from cmux-transport carrying the exact envelope.
    private func containsSaved(id: String, text: String, allowMissing: Bool = false) throws -> Bool {
        guard text.contains("#" + id + ":") else { throw Failure.identity }
        guard FileManager.default.fileExists(atPath: binding.transcript.path) else {
            if allowMissing { return false }
            throw Failure.record
        }
        let input = try FileHandle(forReadingFrom: binding.transcript)
        defer { try? input.close() }
        var buffer = Data()
        while let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                guard let row = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw Failure.record }
                guard row["type"] as? String == "user", row["isSidechain"] as? Bool != true else { continue }
                if let session = row["sessionId"] as? String, session != binding.session { throw Failure.binding }
                guard row["sessionId"] as? String == binding.session,
                      let origin = row["origin"] as? [String: Any], origin["kind"] as? String == "plugin",
                      origin["name"] as? String == "cmux-transport", origin["asUser"] as? Bool != true,
                      let message = row["message"] as? [String: Any], let content = message["content"] as? String else { continue }
                let envelope = "The cmux-transport plugin sent a message:\n" + text + "\n\n"
                if content.hasPrefix(envelope) { return true }
            }
            if buffer.count > 16 * 1_024 * 1_024 { throw Failure.record }
        }
        return false
    }

    /// Whether a saved record shows its open dialog answered: no tool call still waits for its
    /// result, and a result was saved at or after `since`. Claude saves a refused or interrupted
    /// call's result but runs no hook for it. Reads only the last MiB; an unreadable record,
    /// or one whose results are all older, answers false so the dialog keeps holding.
    public static func toolCallsAnswered(in record: URL, since: Date) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: record) else { return false }
        defer { try? handle.close() }
        let window: UInt64 = 1 << 20
        guard let size = try? handle.seekToEnd(), (try? handle.seek(toOffset: size > window ? size - window : 0)) != nil,
              let data = try? handle.readToEnd() else { return false }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let marker = Data("\"tool_".utf8)
        var waiting: Set<String> = []
        var answeredAt: Date?
        // A cut window starts inside a row, which is skipped.
        for line in data.split(separator: 10).dropFirst(size > window ? 1 : 0) where line.range(of: marker) != nil {
            guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let parts = (row["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            for part in parts {
                if part["type"] as? String == "tool_use", let id = part["id"] as? String { waiting.insert(id) }
                if part["type"] as? String == "tool_result", let id = part["tool_use_id"] as? String {
                    waiting.remove(id)
                    if let stamp = row["timestamp"] as? String, let saved = format.date(from: stamp) { answeredAt = saved }
                }
            }
        }
        return waiting.isEmpty && answeredAt.map { $0 >= since } == true
    }

    private static let bindingReason = String(localized: "trace.team.delivery.binding", defaultValue: "Recipient binding changed; not retried.")
    private enum Failure: Error { case binding, identity, record }
}
