import Testing
@testable import CmuxTrace

@Suite("Agent validation")
struct AgentValidationTests {
    private let validator = WorkflowValidator()

    private func errors(_ workflow: Workflow) -> [WorkflowValidationError] {
        validator.errors(in: workflow)
    }

    private func workflow(_ blocks: [WorkflowBlock], agents: [WorkflowAgent] = AgentFileTests.agents, judge: String? = nil) -> Workflow {
        Workflow(id: "wf", name: "Agents", createdAtMs: 1, updatedAtMs: 1, blocks: blocks, agents: agents, judgeAgentID: judge)
    }

    private func worker(_ id: String, agent: String?, effort: EffortLevel = .medium) -> WorkflowBlock {
        .worker(WorkerBlock(id: id, name: "Step", prompt: "Do it", model: .appDefault, effort: effort, agentID: agent))
    }

    @Test func theFullAgentWorkflowIsValid() {
        #expect(errors(AgentFileTests.agentWorkflow()).isEmpty)
    }

    @Test func agentsNeedASafeUniqueIDAndAName() {
        let agents = [
            WorkflowAgent(id: "bad id", name: "One", provider: .claude, model: .appDefault, effort: .low),
            WorkflowAgent(id: "twin", name: " ", provider: .claude, model: .appDefault, effort: .low),
            WorkflowAgent(id: "twin", name: "Two", provider: .codex, model: .accountDefault, effort: .low),
        ]
        let found = errors(workflow([worker("a", agent: nil)], agents: agents))
        #expect(found.map(\.code) == [.agentInvalidID, .agentEmptyName, .agentDuplicateID])
        #expect(found.map(\.message) == [
            "Agent id \"bad id\" must use only letters, digits, dots, underscores, or hyphens.",
            "Agent name is required.",
            "Duplicate agent id twin.",
        ])
    }

    @Test(arguments: [
        (SessionProvider.claude, EffortLevel.ultra, "Agent \"Solo\" uses ultra effort, which Claude does not support."),
        (.codex, .max, "Agent \"Solo\" uses max effort, which Codex does not support."),
    ])
    func anAgentsEffortMustBeOneItsProviderRuns(provider: SessionProvider, effort: EffortLevel, message: String) {
        let agent = WorkflowAgent(id: "solo", name: "Solo", provider: provider, model: .accountDefault, effort: effort)
        #expect(errors(workflow([worker("a", agent: nil)], agents: [agent])).map(\.message) == [message])
        let allowed = EffortLevel.allCases.filter { $0.isSupported(by: provider) }
        #expect(allowed.count == 5 && !allowed.contains(effort))
    }

    @Test func eachProviderRunsItsOwnTopLevel() {
        #expect(EffortLevel.allCases.filter { $0.isSupported(by: .claude) } == [.low, .medium, .high, .xhigh, .max])
        #expect(EffortLevel.allCases.filter { $0.isSupported(by: .codex) } == [.low, .medium, .high, .xhigh, .ultra])
    }

    @Test func ultraEffortWithoutAnAgentIsRefused() {
        let found = errors(workflow([worker("a", agent: nil, effort: .ultra)]))
        #expect(found.map(\.code) == [.blockUnsupportedEffort])
        #expect(found.first?.message == "Ultra effort needs a Codex agent.")
        #expect(found.first?.blockID == "a")
        #expect(errors(workflow([worker("a", agent: "coder", effort: .ultra)])).isEmpty)
        for block: WorkflowBlock in [
            .llm(LLMBlock(id: "b", name: "B", prompt: "p", model: .appDefault, effort: .ultra, outputVar: nil)),
            .map(MapBlock(id: "b", name: "B", listVar: "rows", itemVar: "row", prompt: "p", model: .appDefault, effort: .ultra, outputVar: nil)),
            .pool(PoolBlock(id: "b", name: "B", listVar: "rows", itemVar: "row", concurrency: 2, prompt: "p", model: .appDefault, effort: .ultra, outputVar: nil)),
            .parallel(ParallelBlock(id: "b", name: "B", workers: [WorkerBlock(id: "x", name: "X", prompt: "p", model: .appDefault, effort: .ultra)], mergerGoal: "m", mergerModel: .appDefault)),
        ] {
            #expect(errors(workflow([block])).map(\.code) == [.blockUnsupportedEffort])
        }
    }

    @Test func everyAgentReferenceMustExist() {
        let ghost = "ghost"
        let blocks: [WorkflowBlock] = [
            worker("w", agent: ghost),
            .parallel(ParallelBlock(id: "par", name: "P", workers: [WorkerBlock(id: "x", name: "X", prompt: "p", model: .appDefault, effort: .low, agentID: ghost)], mergerGoal: "m", mergerModel: .appDefault)),
            .parallel(ParallelBlock(id: "par2", name: "P", workers: [WorkerBlock(id: "x", name: "X", prompt: "p", model: .appDefault, effort: .low)], mergerGoal: "m", mergerModel: .appDefault, mergerAgentID: ghost)),
            .loop(LoopBlock(id: "l", name: "L", loopBackToBlockID: "w", goal: "g", maxIterations: 2, evaluatorModel: .judge, evaluatorAgentID: ghost)),
            .reduce(ReduceBlock(id: "r", name: "R", inputVar: "x", mode: .llm, separator: "", mergerGoal: "m", mergerModel: .judge, outputVar: nil, mergerAgentID: ghost)),
            .llm(LLMBlock(id: "q", name: "Q", prompt: "p", model: .judge, effort: .low, outputVar: nil, agentID: ghost)),
            .evaluator(EvaluatorBlock(id: "e", name: "E", goal: "g", evaluatorModel: .judge, evaluatorAgentID: ghost)),
            .map(MapBlock(id: "m", name: "M", listVar: "rows", itemVar: "row", prompt: "p", model: .judge, effort: .low, outputVar: nil, agentID: ghost)),
            .pool(PoolBlock(id: "p", name: "P", listVar: "rows", itemVar: "row", concurrency: 2, prompt: "p", model: .judge, effort: .low, outputVar: nil, agentID: ghost)),
            .message(MessageBlock(id: "msg", name: "Msg", targetAgentID: ghost, text: "hi")),
        ]
        let found = errors(workflow(blocks, judge: ghost))
        #expect(found.map(\.code) == Array(repeating: .unknownAgent, count: blocks.count + 1))
        #expect(found.map(\.blockID) == [nil] + blocks.map(\.id))
        #expect(found.first?.message == "Judge agent \"ghost\" does not exist.")
        #expect(found.last?.message == "Agent \"ghost\" does not exist.")
    }

    @Test func aMessageNeedsTextATargetAndAGoalWhenItHasOne() {
        let used = worker("a", agent: "coder")
        func codes(_ message: MessageBlock) -> [WorkflowValidationCode] {
            errors(workflow([used, .message(message)])).map(\.code)
        }
        #expect(codes(MessageBlock(id: "m", name: "M", targetAgentID: "coder", text: "Status?")).isEmpty)
        #expect(codes(MessageBlock(id: "m", name: "M", targetAgentID: "coder", text: " ")) == [.messageEmptyText])
        #expect(codes(MessageBlock(id: "m", name: "M", targetAgentID: "", text: "Status?")) == [.messageNeedsTarget])
        #expect(codes(MessageBlock(id: "m", name: "M", targetAgentID: "coder", text: "Status?", goal: "  ")) == [.messageEmptyGoal])
        #expect(codes(MessageBlock(id: "m", name: "", targetAgentID: "coder", text: "Status?", outputVar: "1x")) == [.blockEmptyName, .invalidOutputVar])
        let messages = errors(workflow([used, .message(MessageBlock(id: "m", name: "M", targetAgentID: "", text: "", goal: ""))])).map(\.message)
        #expect(messages == [
            "Message block needs an agent to send to.",
            "Message block needs text to send.",
            "Message goal is empty: remove it or say what the reply must achieve.",
        ])
    }

    @Test func aMessageGoesToAnAgentAnEarlierStepUses() {
        let message = WorkflowBlock.message(MessageBlock(id: "m", name: "Ping", targetAgentID: "coder", text: "Status?"))
        let first = errors(workflow([message, worker("later", agent: "coder")]))
        #expect(first.map(\.code) == [.messageTargetNotUsed])
        #expect(first.first?.message == "Message \"Ping\" must go to an agent that an earlier step uses.")
        #expect(first.first?.blockID == "m")
        #expect(errors(workflow([worker("other", agent: "planner"), message])).map(\.code) == [.messageTargetNotUsed])
        let throughParallel = WorkflowBlock.parallel(ParallelBlock(
            id: "par",
            name: "P",
            workers: [WorkerBlock(id: "x", name: "X", prompt: "p", model: .appDefault, effort: .low, agentID: "coder")],
            mergerGoal: "m",
            mergerModel: .appDefault
        ))
        #expect(errors(workflow([throughParallel, message])).isEmpty)
    }
}
