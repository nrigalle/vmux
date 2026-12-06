import Testing
@testable import CmuxTrace

@Suite("Validation")
struct ValidationTests {
    private let validator = WorkflowValidator()

    private func codes(_ workflow: Workflow) -> [WorkflowValidationCode] {
        validator.errors(in: workflow).map(\.code)
    }

    @Test func aCompleteWorkflowIsValid() {
        #expect(validator.errors(in: Fixtures.workflow([.worker(Fixtures.worker("b1"))])).isEmpty)
    }

    @Test func workflowLevelChecks() {
        #expect(codes(Fixtures.workflow([.worker(Fixtures.worker("b1"))], name: "   ")).contains(.emptyName))
        #expect(codes(Fixtures.workflow([])) == [.noBlocks])
        #expect(codes(Fixtures.workflow([], name: "")) == [.emptyName, .noBlocks])
        let several = codes(Fixtures.workflow([.worker(WorkerBlock(id: "b1", name: "", prompt: "", model: .accountDefault, effort: .low))], name: ""))
        #expect(several.sorted { $0.rawValue < $1.rawValue } == [.blockEmptyName, .blockEmptyPrompt, .emptyName])
    }

    @Test func blockIDs() {
        let errors = validator.errors(in: Fixtures.workflow([.worker(Fixtures.worker("dup", name: "A")), .worker(Fixtures.worker("dup", name: "B"))]))
        #expect(errors.contains { $0.code == .duplicateBlockID && $0.message == "Duplicate block id dup." })
        #expect(codes(Fixtures.workflow([.worker(Fixtures.worker("bad::id"))])).contains(.invalidBlockID))
        #expect(codes(Fixtures.workflow([.worker(Fixtures.worker(String(repeating: "a", count: 129)))])).contains(.invalidBlockID))
        #expect(!codes(Fixtures.workflow([.worker(Fixtures.worker("a.b_c-1"))])).contains(.invalidBlockID))
        let message = validator.errors(in: Fixtures.workflow([.worker(Fixtures.worker("-x"))])).first?.message
        #expect(message == "Block id \"-x\" must use only letters, digits, dots, underscores, or hyphens.")
    }

    @Test func parallelBlocks() {
        let empty = ParallelBlock(id: "p1", name: "Split", workers: [], mergerGoal: "Combine", mergerModel: .accountDefault)
        #expect(codes(Fixtures.workflow([.parallel(empty)])).contains(.parallelNeedsWorker))
        var blank = empty
        blank.workers = [Fixtures.worker("w1")]
        blank.mergerGoal = "  "
        #expect(codes(Fixtures.workflow([.parallel(blank)])).contains(.mergerEmptyGoal))
        var propagated = empty
        propagated.workers = [Fixtures.worker("w1", prompt: "")]
        #expect(validator.errors(in: Fixtures.workflow([.parallel(propagated)])).first { $0.code == .blockEmptyPrompt }?.blockID == "p1")
        var reserved = empty
        reserved.workers = [Fixtures.worker("same"), Fixtures.worker("same"), Fixtures.worker("_merger")]
        let reservedCodes = codes(Fixtures.workflow([.parallel(reserved)]))
        #expect(reservedCodes.contains(.parallelDuplicateWorkerID) && reservedCodes.contains(.parallelInvalidWorkerID))
        var tooMany = empty
        tooMany.workers = (0...20).map { Fixtures.worker("worker-\($0)") }
        #expect(codes(Fixtures.workflow([.parallel(tooMany)])).contains(.parallelTooManyWorkers))
    }

    @Test func loopsAndConditionsPointTheRightWay() {
        func loop(_ target: String?, iterations: Int = 3, goal: String = "Done") -> WorkflowBlock {
            .loop(LoopBlock(id: "l1", name: "Loop", loopBackToBlockID: target, goal: goal, maxIterations: iterations, evaluatorModel: .accountDefault))
        }
        #expect(codes(Fixtures.workflow([loop("t", iterations: 0)])).contains(.loopNeedsIterations))
        #expect(codes(Fixtures.workflow([loop(nil)])).contains(.loopNeedsTarget))
        #expect(codes(Fixtures.workflow([loop("t", goal: " ")])).contains(.loopEmptyGoal))
        #expect(codes(Fixtures.workflow([loop("missing")])) == [.loopTargetMissing])
        #expect(codes(Fixtures.workflow([loop("l1")])) == [.loopTargetNotEarlier])
        #expect(codes(Fixtures.workflow([.worker(Fixtures.worker("a")), loop("a")])).isEmpty)

        func condition(_ target: String?) -> WorkflowBlock {
            .condition(ConditionBlock(id: "c1", name: "If", expression: "${vars.x}", skipToBlockID: target))
        }
        #expect(codes(Fixtures.workflow([condition("missing")])) == [.conditionTargetMissing])
        #expect(codes(Fixtures.workflow([.worker(Fixtures.worker("a")), condition("a")])) == [.conditionTargetNotLater])
        #expect(codes(Fixtures.workflow([condition("a"), .worker(Fixtures.worker("a"))])).isEmpty)
        #expect(codes(Fixtures.workflow([.condition(ConditionBlock(id: "c1", name: "If", expression: "  ", skipToBlockID: nil))])) == [.conditionEmptyExpression])
    }

    @Test func deterministicBlocks() {
        #expect(codes(Fixtures.workflow([.script(ScriptBlock(id: "s", name: "S", interpreter: .sh, code: " ", outputVar: "1bad"))])) == [.scriptEmptyCode, .invalidOutputVar])
        func http(_ url: String) -> [WorkflowValidationCode] {
            codes(Fixtures.workflow([.http(HTTPBlock(id: "h", name: "H", method: .get, url: url, headers: [], body: nil, outputVar: nil))]))
        }
        #expect(http("") == [.httpEmptyURL])
        #expect(http("ftp://x") == [.httpInvalidURL])
        #expect(http("HTTPS://x").isEmpty)
        #expect(http("${vars.base}/x").isEmpty)
        #expect(codes(Fixtures.workflow([.file(FileBlock(id: "f", name: "F", operation: .read, path: " ", content: "", outputVar: nil))])) == [.fileEmptyPath])
        #expect(codes(Fixtures.workflow([.wait(WaitBlock(id: "w", name: "W", durationMs: -1))])) == [.waitInvalidDuration])
        #expect(codes(Fixtures.workflow([.wait(WaitBlock(id: "w", name: "W", durationMs: .infinity))])) == [.waitInvalidDuration])
        let reduce = ReduceBlock(id: "r", name: "R", inputVar: " ", mode: .llm, separator: "", mergerGoal: "", mergerModel: .accountDefault, outputVar: nil)
        #expect(codes(Fixtures.workflow([.reduce(reduce)])) == [.reduceEmptyInput, .mergerEmptyGoal])
    }

    @Test func agentBlocks() {
        #expect(codes(Fixtures.workflow([.llm(LLMBlock(id: "l", name: "", prompt: "", model: .accountDefault, effort: .low, outputVar: nil))])) == [.blockEmptyName, .blockEmptyPrompt])
        #expect(codes(Fixtures.workflow([.evaluator(EvaluatorBlock(id: "e", name: "E", goal: "", evaluatorModel: .accountDefault))])) == [.evaluatorEmptyGoal])
        let map = MapBlock(id: "m", name: "M", listVar: "", itemVar: "1x", prompt: "", model: .accountDefault, effort: .low, outputVar: nil)
        #expect(codes(Fixtures.workflow([.map(map)])) == [.mapEmptyList, .mapInvalidItemVar, .blockEmptyPrompt])
        for concurrency in [0, 21] {
            let pool = PoolBlock(id: "p", name: "P", listVar: "rows", itemVar: "item", concurrency: concurrency, prompt: "x", model: .accountDefault, effort: .low, outputVar: nil)
            #expect(codes(Fixtures.workflow([.pool(pool)])) == [.poolInvalidConcurrency])
        }
    }

    @Test func pausesAndTables() {
        #expect(codes(Fixtures.workflow([.approval(ApprovalBlock(id: "a", name: "A", message: " "))])) == [.blockEmptyPrompt])
        let input = InputBlock(id: "i", name: "I", message: "Fill", columns: [
            InputColumn(key: "", label: "Empty", kind: .text),
            InputColumn(key: "bad key", label: "Bad", kind: .text),
            InputColumn(key: "site", label: "Site", kind: .url),
            InputColumn(key: "site", label: "", kind: .enum),
        ], outputVar: nil)
        let errors = validator.errors(in: Fixtures.workflow([.input(input)]))
        #expect(errors.map(\.code) == [.inputColumnEmptyKey, .inputColumnInvalidKey, .inputDuplicateColumnKey, .inputColumnEmptyLabel, .inputEnumNeedsOptions])
        #expect(errors.last?.message == "Dropdown column \"\" needs at least one option.")
        #expect(codes(Fixtures.workflow([.input(InputBlock(id: "i", name: "I", message: "m", columns: [], outputVar: nil))])) == [.inputNoColumns])
    }

    @Test func triggers() {
        let workflow = Fixtures.workflow([.worker(Fixtures.worker("a"))], triggers: [
            .schedule(recurrence: .weekly(weekdays: [], atMinute: 540), isEnabled: true),
            .schedule(recurrence: .interval(everyMs: 0), isEnabled: true),
            .webhook(token: "  ", isEnabled: true),
        ])
        #expect(codes(workflow) == [.triggerInvalidSchedule, .triggerInvalidSchedule, .triggerEmptyToken])
    }
}
