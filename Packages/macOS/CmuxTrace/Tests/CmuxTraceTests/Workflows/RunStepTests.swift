import Testing
@testable import CmuxTrace

@Suite("Steps, pauses and ranges")
struct RunStepTests {
    private func start(_ blocks: [WorkflowBlock]) -> WorkflowRunState {
        WorkflowRunState(starting: Fixtures.workflow(blocks), runID: "r", startedAtMs: 100, cwd: "/work")
    }

    @Test func deterministicSteps() {
        var state = start([Fixtures.script("s1"), Fixtures.script("h2")])
        state.applyStepStarted(blockID: "s1", at: 200)
        #expect(state.blocks[0].status == .running && state.blocks[0].startedAtMs == 200)
        state.applyStepDone(blockID: "s1", output: "build output", at: 300)
        #expect(state.blocks[0].status == .done && state.blocks[0].output == "build output" && state.blocks[0].endedAtMs == 300)
        #expect(state.status == .running)
        #expect(state.blockOutputs == ["s1": "build output"])
        state.applyStepFailed(blockID: "h2", reason: "exit 1", at: 400)
        #expect(state.blocks[1].failureReason == "exit 1" && state.status == .failed)

        var single = start([Fixtures.script("s1")])
        single.applyStepDone(blockID: "s1", output: "out", at: 300)
        #expect(single.status == .completed && single.endedAtMs == 300)
    }

    @Test func logsKeepTheirTail() {
        var state = start([Fixtures.script("s1")])
        state.applyStepStarted(blockID: "s1", at: 1)
        state.applyStepLog(blockID: "s1", chunk: String(repeating: "a", count: WorkflowRunState.logTailLimit))
        state.applyStepLog(blockID: "s1", chunk: "tail")
        #expect(state.blocks[0].logTail?.utf16Length == WorkflowRunState.logTailLimit)
        #expect(state.blocks[0].logTail?.hasSuffix("aaaatail") == true)
    }

    @Test func workerOutputsFeedBlockReferences() {
        var state = start([.worker(Fixtures.worker("w1"))])
        state.applyBlockSpawned(blockID: "w1", sessionID: "sess", promptSent: "prompt", at: 110)
        state.applyBlockStopped(blockID: "w1", at: 120)
        state.applyWorkerOutput(blockID: "w1", output: "the worker said this")
        #expect(state.blockOutputs == ["w1": "the worker said this"])
    }

    @Test func conditionRanges() {
        let blocks: [WorkflowBlock] = [
            Fixtures.script("a"),
            .condition(ConditionBlock(id: "c", name: "Cond", expression: "x", skipToBlockID: "join")),
            Fixtures.script("b1"), Fixtures.script("b2"), Fixtures.script("join"),
        ]
        let workflow = Fixtures.workflow(blocks)
        #expect(workflow.blocksSkipped(byCondition: "c", skipTo: "join") == ["b1", "b2"])
        #expect(workflow.blocksSkipped(byCondition: "c", skipTo: nil) == ["b1", "b2", "join"])
        #expect(workflow.blocksSkipped(byCondition: "c", skipTo: "missing") == ["b1", "b2", "join"])
        #expect(workflow.blocksSkipped(byCondition: "c", skipTo: "b1").isEmpty)
    }

    @Test func skippingNeverTouchesBlocksThatRan() {
        var state = start([Fixtures.script("a"), Fixtures.script("b")])
        state.applyStepDone(blockID: "a", output: "out", at: 10)
        state.applyBlocksSkipped(["a", "b"], at: 20)
        #expect(state.blocks.map(\.status) == [.done, .skipped])
        #expect(state.blocks[1].startedAtMs == 20 && state.blocks[1].endedAtMs == 20)
        #expect(state.status == .completed)
    }

    @Test func loopRanges() {
        let loop = LoopBlock(id: "l", name: "L", loopBackToBlockID: "b", goal: "g", maxIterations: 3, evaluatorModel: .accountDefault)
        let workflow = Fixtures.workflow([Fixtures.script("a"), Fixtures.script("b"), Fixtures.script("c"), .loop(loop)])
        #expect(workflow.blocksInLoop(loop) == ["b", "c", "l"])
        var backwards = loop
        backwards.loopBackToBlockID = "l"
        #expect(workflow.blocksInLoop(backwards).isEmpty)
        #expect(loop.evaluatorPrompt == "Loop evaluator (max 3 iterations).\n\nGoal: g\n\nReport SUCCESS if a new iteration is needed, or LOOP_DONE if the goal is met.")
    }

    @Test func approvalsPauseThenContinue() {
        var state = start([.approval(ApprovalBlock(id: "ok", name: "Review", message: "ok?")), Fixtures.script("after")])
        state.applyPausedForPerson(blockID: "ok", message: ApprovalBlock.defaultMessage, at: 5)
        #expect(state.status == .pausedNeedsInput && state.approvalAwaitingPerson == "ok" && state.inputAwaitingPerson == nil)
        state.applyApprovalApproved(blockID: "ok", at: 6)
        #expect(state.blocks[0].output == "approved" && state.status == .running && state.approvalAwaitingPerson == nil)
    }

    @Test func tablesAreNormalizedWithExactMessages() {
        let block = InputBlock(id: "in", name: "Leads", message: "m", columns: [
            InputColumn(key: "site", label: "Site", kind: .url, isRequired: true),
            InputColumn(key: "category", label: "Category", kind: .enum, options: ["Massage", "Hair salon"]),
        ], outputVar: "rows")
        let normalizer = InputRowNormalizer()
        func message(_ rows: [JSONValue]) -> String? {
            if case let .failure(rejection) = normalizer.normalize(rows, for: block) { return rejection.message }
            return nil
        }
        #expect(message([]) == "Add at least one row before continuing.")
        #expect(message(Array(repeating: .object(JSONObject([("site", .string("x"))])), count: 501)) == "Input tables are limited to 500 rows per run.")
        #expect(message([.string("row")]) == "Row 1 is not a valid input row.")
        #expect(message([.object(JSONObject([("site", .number(1))]))]) == "Row 1, \"Site\" must be text.")
        #expect(message([.object(JSONObject([("site", .string("x"))])), .object(JSONObject([("site", .string(" "))]))]) == "Row 2, \"Site\" is required.")
        #expect(message([.object(JSONObject([("site", .string("x")), ("category", .string("Plumber"))]))]) == "Row 1, \"Category\" must use one of its configured options.")

        let rows = normalizer.normalize([["category": "Massage", "site": "a.com", "extra": "dropped"]], for: block)
        guard case let .success(normalized) = rows else {
            Issue.record("expected rows")
            return
        }
        #expect(normalized.map(\.jsonLine) == [#"{"site":"a.com","category":"Massage"}"#])
        var state = start([.input(block)])
        state.applyPausedForPerson(blockID: "in", message: InputBlock.defaultMessage, at: 1)
        #expect(state.inputAwaitingPerson == "in")
        state.applyInputSubmitted(blockID: "in", rows: normalized, at: 2)
        #expect(state.variables["rows"] == #"{"site":"a.com","category":"Massage"}"#)
        #expect(state.status == .completed)
    }

    @Test func listSourcesAndItems() throws {
        #expect(WorkflowListSource(listVar: "${vars.rows}", variables: [:]) == .template("${vars.rows}"))
        #expect(WorkflowListSource(listVar: "rows", variables: ["rows": ""]) == .variable("rows"))
        #expect(WorkflowListSource(listVar: "leads.txt", variables: [:]) == .workspaceFile(path: "leads.txt"))
        #expect(try WorkflowListSource.items(from: " a \r\n\nb\n  ") == ["a", "b"])
        let tooMany = (0...500).map(String.init).joined(separator: "\n")
        #expect(throws: WorkflowListSource.TooManyItems(count: 501)) { try WorkflowListSource.items(from: tooMany) }
        #expect(WorkflowListSource.TooManyItems(count: 501).message == "This block received 501 items, above the safe limit of 500. Split the list into smaller runs.")
    }

    @Test func reduceConcatJoinsTrimmedLines() {
        let reduce = ReduceBlock(id: "r", name: "R", inputVar: "items", mode: .concat, separator: ", ", mergerGoal: "", mergerModel: .accountDefault, outputVar: nil)
        #expect(reduce.concatenated(" a\n\n b \r\nc") == "a, b, c")
        #expect(reduce.sessionPrompt(interpolatedGoal: "Summarize", input: "a\nb") == "Summarize\n\n<input>\na\nb\n</input>")
    }
}
