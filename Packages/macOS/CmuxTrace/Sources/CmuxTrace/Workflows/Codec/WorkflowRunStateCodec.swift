public import Foundation

/// Reads and writes run files (schema version 2; version 1 is still read).
///
/// A bad block run, session, parallel state or agent session rejects the whole file. Version 1 files
/// load with no folder; version 2 files must carry `cwd` as null or a non-empty string. Unknown keys
/// are ignored, optional fields accept null or absence, and only string variables are kept.
/// `agentSessions` is written only when a run has some, so runs without agents keep their file shape.
public struct WorkflowRunStateCodec: Sendable {
    private let workflows = WorkflowCodec()

    /// Creates a codec.
    public init() {}

    /// The run state in `value`, or nil when the file is not a valid run.
    public func decode(_ value: JSONValue) -> WorkflowRunState? {
        guard let object = value.objectValue, let version = object.number("schemaVersion"),
              version == 1 || version == Double(WorkflowRunState.schemaVersion),
              let runID = object.string("runId"), let workflowID = object.string("pipelineId"),
              let startedAtMs = object.number("startedAtMs"),
              let status = object.enumeration("status", as: RunStatus.self)
        else { return nil }

        let cwd: String?
        if version == 1 {
            cwd = nil
        } else {
            guard let raw = object["cwd"] else { return nil }
            if raw.isNull {
                cwd = nil
            } else if let folder = raw.stringValue, !folder.isEmpty {
                cwd = folder
            } else {
                return nil
            }
        }

        guard let snapshot = object["pipelineSnapshot"].flatMap(workflows.decode), let rawBlocks = object.array("blocks"),
              let agentSessions = decodeAgentSessions(object["agentSessions"])
        else { return nil }
        var blocks: [BlockRun] = []
        for raw in rawBlocks {
            guard let block = decodeBlockRun(raw) else { return nil }
            blocks.append(block)
        }
        var variables: [String: String] = [:]
        for (key, value) in object.object("variables")?.entries ?? [] {
            if let text = value.stringValue { variables[key] = text }
        }
        return WorkflowRunState(
            runID: runID,
            workflowID: workflowID,
            name: object.string("name") ?? "",
            cwd: cwd,
            workflowSnapshot: snapshot,
            startedAtMs: startedAtMs,
            endedAtMs: object.number("endedAtMs"),
            status: status,
            blocks: blocks,
            variables: variables,
            agentSessions: agentSessions
        )
    }

    /// The run state in JSON `data`, or nil when the data is not JSON or not a valid run.
    public func decode(_ data: Data) -> WorkflowRunState? {
        guard let value = try? JSONParser().parse(data) else { return nil }
        return decode(value)
    }

    /// The JSON value of `state`, always schema version 2.
    public func encode(_ state: WorkflowRunState) -> JSONValue {
        var variables = JSONObject()
        for key in state.variables.keys.sorted() {
            variables[key] = .string(state.variables[key] ?? "")
        }
        var object = JSONObject([
            ("schemaVersion", .number(Double(WorkflowRunState.schemaVersion))),
            ("runId", .string(state.runID)),
            ("pipelineId", .string(state.workflowID)),
            ("name", .string(state.name)),
            ("cwd", state.cwd.map(JSONValue.string) ?? .null),
            ("pipelineSnapshot", workflows.encode(state.workflowSnapshot)),
            ("startedAtMs", .number(state.startedAtMs)),
            ("endedAtMs", number(state.endedAtMs)),
            ("status", .string(state.status.rawValue)),
            ("blocks", .array(state.blocks.map(encodeBlockRun))),
            ("variables", .object(variables)),
        ])
        if !state.agentSessions.isEmpty { object["agentSessions"] = encodeAgentSessions(state.agentSessions) }
        return .object(object)
    }

    /// The file text of `state`: two-space indented JSON.
    public func encodedText(_ state: WorkflowRunState) -> String {
        JSONWriter().string(from: encode(state), style: .indented(2))
    }

    private func decodeBlockRun(_ value: JSONValue) -> BlockRun? {
        guard let object = value.objectValue, let blockID = object.string("blockId"),
              let status = object.enumeration("status", as: BlockStatus.self),
              let sessions = decodeSessions(object.array("sessions"))
        else { return nil }
        var parallel: ParallelRunState?
        if let raw = object["parallel"], !raw.isNull {
            guard let decoded = decodeParallel(raw) else { return nil }
            parallel = decoded
        }
        return BlockRun(
            blockID: blockID,
            status: status,
            sessions: sessions,
            parallel: parallel,
            output: object.string("output"),
            logTail: object.string("logTail"),
            orchestratorSessionID: object.string("orchestratorSessionId"),
            stuckReason: object.string("stuckReason"),
            failureReason: object.string("failureReason"),
            startedAtMs: object.number("startedAtMs"),
            endedAtMs: object.number("endedAtMs")
        )
    }

    private func decodeParallel(_ value: JSONValue) -> ParallelRunState? {
        guard let object = value.objectValue, let rawWorkers = object.array("workerRuns"),
              let mergerSessions = decodeSessions(object.array("mergerSessions")),
              let mergerStatus = object.enumeration("mergerStatus", as: BlockStatus.self)
        else { return nil }
        var workers: [ParallelWorkerRun] = []
        for raw in rawWorkers {
            guard let worker = raw.objectValue, let workerID = worker.string("workerBlockId"),
                  let status = worker.enumeration("status", as: BlockStatus.self),
                  let sessions = decodeSessions(worker.array("sessions"))
            else { return nil }
            workers.append(ParallelWorkerRun(
                workerBlockID: workerID,
                status: status,
                sessions: sessions,
                stuckReason: worker.string("stuckReason"),
                failureReason: worker.string("failureReason"),
                startedAtMs: worker.number("startedAtMs"),
                endedAtMs: worker.number("endedAtMs")
            ))
        }
        return ParallelRunState(workerRuns: workers, mergerSessions: mergerSessions, mergerStatus: mergerStatus, mergerStuckReason: object.string("mergerStuckReason"))
    }

    private func decodeSessions(_ values: [JSONValue]?) -> [BlockSessionRecord]? {
        guard let values else { return nil }
        var sessions: [BlockSessionRecord] = []
        for value in values {
            guard let object = value.objectValue, let sessionID = object.string("sessionId"),
                  let iteration = object.number("iteration"), let promptSent = object.string("promptSent"),
                  let startedAtMs = object.number("startedAtMs")
            else { return nil }
            var verdict: SessionVerdict?
            if let raw = object.object("verdict"), let kind = raw.enumeration("kind", as: SessionVerdict.Kind.self), let detail = raw.string("detail") {
                verdict = SessionVerdict(kind: kind, detail: detail)
            }
            sessions.append(BlockSessionRecord(
                sessionID: sessionID,
                iteration: Int(exactly: iteration.rounded(.towardZero)) ?? 0,
                promptSent: promptSent,
                summary: object.string("summary"),
                workerOutput: object.string("workerOutput"),
                verdict: verdict,
                startedAtMs: startedAtMs,
                endedAtMs: object.number("endedAtMs")
            ))
        }
        return sessions
    }

    /// Agent sessions: none when absent; nil when an entry is not a valid session record.
    private func decodeAgentSessions(_ value: JSONValue?) -> [WorkflowAgentInstance: AgentSessionRecord]? {
        guard let value else { return [:] }
        guard let items = value.arrayValue else { return nil }
        var sessions: [WorkflowAgentInstance: AgentSessionRecord] = [:]
        for item in items {
            guard let object = item.objectValue, let agentID = object.string("agentId"), let sessionID = object.string("sessionId"),
                  let provider = object.enumeration("provider", as: SessionProvider.self),
                  case let copy = object.nullableNumber("copy"), !copy.isInvalid
            else { return nil }
            var copyNumber: Int?
            if let raw = copy.value {
                guard raw.isJavaScriptInteger, raw >= 1, let whole = Int(exactly: raw) else { return nil }
                copyNumber = whole
            }
            sessions[WorkflowAgentInstance(agentID: agentID, copy: copyNumber)] = AgentSessionRecord(sessionID: sessionID, provider: provider)
        }
        return sessions
    }

    /// Agent sessions ordered by agent, the agent's own conversation before its copies.
    private func encodeAgentSessions(_ sessions: [WorkflowAgentInstance: AgentSessionRecord]) -> JSONValue {
        let ordered = sessions.sorted { lhs, rhs in
            lhs.key.agentID != rhs.key.agentID ? lhs.key.agentID < rhs.key.agentID : (lhs.key.copy ?? 0) < (rhs.key.copy ?? 0)
        }
        return .array(ordered.map { instance, record in
            .object(JSONObject([
                ("agentId", .string(instance.agentID)),
                ("copy", instance.copy.map { JSONValue.number(Double($0)) } ?? .null),
                ("sessionId", .string(record.sessionID)),
                ("provider", .string(record.provider.rawValue)),
            ]))
        })
    }

    private func encodeBlockRun(_ block: BlockRun) -> JSONValue {
        var object = JSONObject([
            ("blockId", .string(block.blockID)),
            ("status", .string(block.status.rawValue)),
            ("sessions", .array(block.sessions.map(encodeSession))),
            ("parallel", block.parallel.map(encodeParallel) ?? .null),
            ("output", block.output.map(JSONValue.string) ?? .null),
        ])
        if let logTail = block.logTail, !logTail.isEmpty { object["logTail"] = .string(logTail) }
        if let orchestrator = block.orchestratorSessionID, !orchestrator.isEmpty { object["orchestratorSessionId"] = .string(orchestrator) }
        object["stuckReason"] = block.stuckReason.map(JSONValue.string) ?? .null
        object["failureReason"] = block.failureReason.map(JSONValue.string) ?? .null
        object["startedAtMs"] = number(block.startedAtMs)
        object["endedAtMs"] = number(block.endedAtMs)
        return .object(object)
    }

    private func encodeParallel(_ parallel: ParallelRunState) -> JSONValue {
        .object(JSONObject([
            ("workerRuns", .array(parallel.workerRuns.map { worker in
                .object(JSONObject([
                    ("workerBlockId", .string(worker.workerBlockID)),
                    ("status", .string(worker.status.rawValue)),
                    ("sessions", .array(worker.sessions.map(encodeSession))),
                    ("stuckReason", worker.stuckReason.map(JSONValue.string) ?? .null),
                    ("failureReason", worker.failureReason.map(JSONValue.string) ?? .null),
                    ("startedAtMs", number(worker.startedAtMs)),
                    ("endedAtMs", number(worker.endedAtMs)),
                ]))
            })),
            ("mergerSessions", .array(parallel.mergerSessions.map(encodeSession))),
            ("mergerStatus", .string(parallel.mergerStatus.rawValue)),
            ("mergerStuckReason", parallel.mergerStuckReason.map(JSONValue.string) ?? .null),
        ]))
    }

    private func encodeSession(_ session: BlockSessionRecord) -> JSONValue {
        var object = JSONObject([
            ("sessionId", .string(session.sessionID)),
            ("iteration", .number(Double(session.iteration))),
            ("promptSent", .string(session.promptSent)),
            ("summary", session.summary.map(JSONValue.string) ?? .null),
            ("workerOutput", session.workerOutput.map(JSONValue.string) ?? .null),
        ])
        if let verdict = session.verdict {
            object["verdict"] = .object(JSONObject([("kind", .string(verdict.kind.rawValue)), ("detail", .string(verdict.detail))]))
        }
        object["startedAtMs"] = .number(session.startedAtMs)
        object["endedAtMs"] = number(session.endedAtMs)
        return .object(object)
    }

    private func number(_ value: Double?) -> JSONValue {
        value.map(JSONValue.number) ?? .null
    }
}
