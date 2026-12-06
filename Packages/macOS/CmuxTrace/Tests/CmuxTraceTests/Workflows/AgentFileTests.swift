import Foundation
import Testing
@testable import CmuxTrace

@Suite("Agents in workflow and run files")
struct AgentFileTests {
    private let codec = WorkflowCodec()
    private let runs = WorkflowRunStateCodec()
    private let parser = JSONParser()
    private static let codexModel = ModelChoice(rawValue: "gpt-6-codex")!

    static let agents = [
        WorkflowAgent(id: "planner", name: "Planner", provider: .claude, model: .appDefault, effort: .max, permissionMode: .acceptEdits),
        WorkflowAgent(id: "coder", name: "Coder", provider: .codex, model: codexModel, effort: .ultra),
    ]

    /// Every block field that names an agent, a message of each shape, and a Codex judge.
    static func agentWorkflow() -> Workflow {
        let worker = WorkerBlock(id: "w", name: "Plan", prompt: "Plan", model: .appDefault, effort: .high, agentID: "planner")
        let parallel = ParallelBlock(
            id: "par",
            name: "Split",
            workers: [
                WorkerBlock(id: "a", name: "A", prompt: "A", model: .appDefault, effort: .low, agentID: "coder"),
                WorkerBlock(id: "b", name: "B", prompt: "B", model: .appDefault, effort: .low),
            ],
            mergerGoal: "Merge",
            mergerModel: .accountDefault,
            mergerAgentID: "planner"
        )
        return Workflow(id: "wf", name: "Agents", createdAtMs: 1, updatedAtMs: 2, blocks: [
            .worker(worker),
            .parallel(parallel),
            .loop(LoopBlock(id: "l", name: "Again", loopBackToBlockID: "w", goal: "Done", maxIterations: 3, evaluatorModel: .judge, evaluatorAgentID: "planner")),
            .reduce(ReduceBlock(id: "r", name: "R", inputVar: "x", mode: .llm, separator: "", mergerGoal: "M", mergerModel: .judge, outputVar: nil, mergerAgentID: "coder")),
            .llm(LLMBlock(id: "q", name: "Q", prompt: "Q", model: .judge, effort: .medium, outputVar: "answer", agentID: "coder")),
            .evaluator(EvaluatorBlock(id: "e", name: "E", goal: "G", evaluatorModel: .judge, evaluatorAgentID: "coder")),
            .map(MapBlock(id: "m", name: "M", listVar: "rows", itemVar: "row", prompt: "P", model: .judge, effort: .low, outputVar: nil, agentID: "planner")),
            .pool(PoolBlock(id: "p", name: "P", listVar: "rows", itemVar: "row", concurrency: 3, prompt: "P", model: .judge, effort: .low, outputVar: nil, agentID: "coder")),
            .message(MessageBlock(id: "ask", name: "Ask", targetAgentID: "coder", text: "Status of ${vars.ticket}?")),
            .message(MessageBlock(id: "tell", name: "Tell", targetAgentID: "planner", text: "Ship it", waitsForReply: false, goal: "It confirms", outputVar: "reply")),
        ], agents: agents, judgeAgentID: "coder")
    }

    private func object(_ workflow: Workflow) throws -> JSONObject {
        try #require(parser.parse(codec.encodedText(workflow)).objectValue)
    }

    @Test func everyAgentFieldRoundTrips() throws {
        let workflow = Self.agentWorkflow()
        #expect(codec.decode(.object(try object(workflow))) == workflow)
    }

    @Test func agentsAndReferencesAreWrittenUnderTheirKeys() throws {
        let root = try object(Self.agentWorkflow())
        #expect(root["judgeAgentId"] == .string("coder"))
        let agents = try #require(root["agents"]?.arrayValue)
        #expect(agents.last == .object(JSONObject([
            ("id", .string("coder")), ("name", .string("Coder")), ("provider", .string("codex")),
            ("model", .string("gpt-6-codex")), ("effort", .string("ultra")), ("permissionMode", .null),
        ])))
        #expect(agents.first?.objectValue?["permissionMode"] == .string("acceptEdits"))
        let blocks = try #require(root["blocks"]?.arrayValue).compactMap(\.objectValue)
        #expect(blocks[0]["agentId"] == .string("planner"))
        #expect(blocks[1]["mergerAgentId"] == .string("planner"))
        #expect(blocks[1]["workers"]?.arrayValue?.map { $0.objectValue?["agentId"] } == [.string("coder"), nil])
        #expect(blocks[2]["evaluatorAgentId"] == .string("planner"))
        #expect(blocks[8] == JSONObject([
            ("id", .string("ask")), ("kind", .string("message")), ("name", .string("Ask")), ("targetAgentId", .string("coder")),
            ("text", .string("Status of ${vars.ticket}?")), ("waitsForReply", .bool(true)), ("goal", .null), ("outputVar", .null),
        ]))
    }

    @Test func workflowsWithoutAgentsKeepTheirFileShape() throws {
        let text = codec.encodedText(Fixtures.threeStep())
        for key in ["agents", "judgeAgentId", "agentId", "mergerAgentId", "evaluatorAgentId"] {
            #expect(!text.contains("\"\(key)\""))
        }
        let old = #"{"schemaVersion":1,"id":"p","name":"P","createdAtMs":1,"updatedAtMs":2,"blocks":[{"id":"b","kind":"worker","name":"N","prompt":"x","model":"default","effort":"low"}],"triggers":[]}"#
        let decoded = try #require(codec.decode(try parser.parse(old)))
        #expect(decoded.agents.isEmpty)
        #expect(decoded.judgeAgentID == nil)
        guard case let .worker(worker) = decoded.blocks[0] else {
            Issue.record("expected a worker")
            return
        }
        #expect(worker.agentID == nil)
    }

    @Test func aMessageWaitsForItsReplyUnlessToldOtherwise() throws {
        let text = #"{"schemaVersion":1,"id":"p","name":"P","createdAtMs":1,"updatedAtMs":2,"blocks":[{"id":"m","kind":"message","name":"M","targetAgentId":"a","text":"hi"}]}"#
        guard case let .message(message)? = codec.decode(try parser.parse(text))?.blocks.first else {
            Issue.record("expected a message")
            return
        }
        #expect(message.waitsForReply)
        #expect(message.goal == nil)
        #expect(message.outputVar == nil)
    }

    @Test(arguments: [
        ("agents", JSONValue.string("planner")),
        ("judgeAgentId", .number(3)),
    ])
    func badWorkflowAgentFieldsRejectTheWorkflow(key: String, value: JSONValue) throws {
        var root = try object(Self.agentWorkflow())
        root[key] = value
        #expect(codec.decode(.object(root)) == nil)
    }

    @Test(arguments: ["id", "name", "provider", "model", "effort"])
    func anAgentMissingAFieldRejectsTheWorkflow(field: String) throws {
        var root = try object(Self.agentWorkflow())
        var agents = try #require(root["agents"]?.arrayValue)
        var first = try #require(agents[0].objectValue)
        first[field] = nil
        agents[0] = .object(first)
        root["agents"] = .array(agents)
        #expect(codec.decode(.object(root)) == nil)
    }

    @Test func agentValuesMustBeKnown() throws {
        func decoded(_ change: (inout JSONObject) -> Void) throws -> Workflow? {
            var root = try object(Self.agentWorkflow())
            var agents = try #require(root["agents"]?.arrayValue)
            var first = try #require(agents[0].objectValue)
            change(&first)
            agents[0] = .object(first)
            root["agents"] = .array(agents)
            return codec.decode(.object(root))
        }
        #expect(try decoded { $0["provider"] = .string("gemini") } == nil)
        #expect(try decoded { $0["effort"] = .string("infinite") } == nil)
        #expect(try decoded { $0["model"] = .string("") } == nil)
        #expect(try decoded { $0["permissionMode"] = .string("yolo") } == nil)
        #expect(try decoded { $0["permissionMode"] = nil }?.agents.first?.permissionMode == nil)
        #expect(try decoded { $0["permissionMode"] = .string("plan") }?.agents.first?.permissionMode == .plan)
    }

    @Test(arguments: [
        (0, "agentId"), (1, "mergerAgentId"), (2, "evaluatorAgentId"), (3, "mergerAgentId"), (4, "agentId"),
        (5, "evaluatorAgentId"), (6, "agentId"), (7, "agentId"), (8, "targetAgentId"), (8, "waitsForReply"), (9, "goal"),
    ])
    func aBlockAgentFieldOfTheWrongTypeRejectsTheWorkflow(index: Int, key: String) throws {
        var root = try object(Self.agentWorkflow())
        var blocks = try #require(root["blocks"]?.arrayValue)
        var block = try #require(blocks[index].objectValue)
        block[key] = .number(7)
        blocks[index] = .object(block)
        root["blocks"] = .array(blocks)
        #expect(codec.decode(.object(root)) == nil)
    }

    @Test func runsRememberEachAgentConversation() throws {
        var state = WorkflowRunState(starting: Self.agentWorkflow(), runID: "r1", startedAtMs: 5, cwd: "/work")
        state.applyAgentSessionStarted(WorkflowAgentInstance(agentID: "coder", copy: 2), sessionID: "c2", provider: .codex)
        state.applyAgentSessionStarted(WorkflowAgentInstance(agentID: "planner"), sessionID: "p0", provider: .claude)
        state.applyAgentSessionStarted(WorkflowAgentInstance(agentID: "coder", copy: 1), sessionID: "c1", provider: .codex)
        let root = try #require(parser.parse(runs.encodedText(state)).objectValue)
        #expect(root["agentSessions"]?.arrayValue?.compactMap { $0.objectValue?.string("sessionId") } == ["c1", "c2", "p0"])
        #expect(root["agentSessions"]?.arrayValue?.last == .object(JSONObject([
            ("agentId", .string("planner")), ("copy", .null), ("sessionId", .string("p0")), ("provider", .string("claude")),
        ])))
        #expect(runs.decode(.object(root)) == state)

        state.applyAgentSessionStarted(WorkflowAgentInstance(agentID: "planner"), sessionID: "p1", provider: .claude)
        #expect(state.agentSessions[WorkflowAgentInstance(agentID: "planner")] == AgentSessionRecord(sessionID: "p1", provider: .claude))
    }

    @Test func runsWithoutAgentsKeepTheirFileShapeAndBadRecordsAreRejected() throws {
        let plain = WorkflowRunState(starting: Fixtures.threeStep(), runID: "r1", startedAtMs: 5, cwd: "/work")
        var root = try #require(parser.parse(runs.encodedText(plain)).objectValue)
        #expect(root["agentSessions"] == nil)
        #expect(runs.decode(.object(root))?.agentSessions.isEmpty == true)
        for bad: JSONValue in [
            .string("x"),
            .array([.object(JSONObject([("agentId", .string("a")), ("copy", .number(0)), ("sessionId", .string("s")), ("provider", .string("claude"))]))]),
            .array([.object(JSONObject([("agentId", .string("a")), ("copy", .number(1.5)), ("sessionId", .string("s")), ("provider", .string("claude"))]))]),
            .array([.object(JSONObject([("agentId", .string("a")), ("sessionId", .string("s")), ("provider", .string("gemini"))]))]),
            .array([.object(JSONObject([("agentId", .string("a")), ("provider", .string("codex"))]))]),
        ] {
            root["agentSessions"] = bad
            #expect(runs.decode(.object(root)) == nil)
        }
    }
}
