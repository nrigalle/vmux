import Foundation
import Testing
@testable import CmuxTrace

@Suite("Workflow files")
struct WorkflowCodecTests {
    private let codec = WorkflowCodec()
    private let parser = JSONParser()

    private func roundTrip(_ workflow: Workflow) throws -> Workflow? {
        codec.decode(try parser.parse(codec.encodedText(workflow)))
    }

    private func object(_ workflow: Workflow) throws -> JSONObject {
        try #require(codec.encode(workflow).objectValue)
    }

    private func withFirstBlock(_ workflow: Workflow, _ change: (inout JSONObject) -> Void) throws -> JSONValue {
        var root = try object(workflow)
        var blocks = try #require(root["blocks"]?.arrayValue)
        var first = try #require(blocks[0].objectValue)
        change(&first)
        blocks[0] = .object(first)
        root["blocks"] = .array(blocks)
        return .object(root)
    }

    static let everyKind: [WorkflowBlock] = [
        .worker(WorkerBlock(id: "b1", name: "Step one", prompt: "Do the thing", model: Fixtures.sonnet, effort: .high, restartEachIteration: true)),
        Fixtures.parallel(),
        .loop(LoopBlock(id: "lp1", name: "Repeat", loopBackToBlockID: "b1", goal: "Stop when refined", maxIterations: 4, evaluatorModel: .accountDefault)),
        .script(ScriptBlock(id: "s1", name: "Build", interpreter: .python, code: "print('hi')", outputVar: "build_log")),
        .http(HTTPBlock(id: "h1", name: "Call", method: .post, url: "https://api.test/x", headers: [HTTPBlock.Header(name: "Authorization", value: "Bearer ${vars.token}")], body: nil, outputVar: nil)),
        .file(FileBlock(id: "f1", name: "Save", operation: .write, path: "out/report.md", content: "# ${vars.title}", outputVar: nil)),
        .condition(ConditionBlock(id: "c1", name: "If", expression: "${vars.x} == y", skipToBlockID: "join")),
        .condition(ConditionBlock(id: "c2", name: "If", expression: "${vars.x}", skipToBlockID: nil)),
        .wait(WaitBlock(id: "w1", name: "Pause", durationMs: 2500.5)),
        .reduce(ReduceBlock(id: "r1", name: "Join", inputVar: "items", mode: .concat, separator: ", ", mergerGoal: "", mergerModel: .accountDefault, outputVar: "joined")),
        .llm(LLMBlock(id: "l1", name: "Ask", prompt: "hi ${vars.x}", model: .appDefault, effort: .xhigh, outputVar: "ans")),
        .evaluator(EvaluatorBlock(id: "e1", name: "Gate", goal: "tests pass", evaluatorModel: .accountDefault)),
        .map(MapBlock(id: "m1", name: "Each", listVar: "items", itemVar: "it", prompt: "do ${vars.it}", model: Fixtures.sonnet, effort: .medium, outputVar: "out")),
        Fixtures.pool(),
        .approval(ApprovalBlock(id: "a1", name: "Review", message: "ok?")),
        .input(InputBlock(id: "in1", name: "Collect leads", message: "Fill one row per lead.", columns: [
            InputColumn(key: "site", label: "Site", kind: .url, isRequired: true),
            InputColumn(key: "category", label: "Category", kind: .enum, options: ["Massage", "Hair salon"], isRequired: true, help: "Pick one"),
        ], outputVar: "rows")),
    ]

    @Test func everyBlockKindAndTriggerRoundTrips() throws {
        let workflow = Workflow(id: "p1", name: "All", createdAtMs: 100, updatedAtMs: 200, blocks: Self.everyKind, triggers: [
            .schedule(recurrence: .weekly(weekdays: [5], atMinute: 540), isEnabled: true),
            .schedule(recurrence: .interval(everyMs: 60_000), isEnabled: true),
            .schedule(recurrence: .monthly(day: 31, atMinute: 1_080), isEnabled: true),
            .schedule(recurrence: .daily(atMinute: 0), isEnabled: false),
            .webhook(token: "secret-x", isEnabled: false),
        ])
        #expect(try roundTrip(workflow) == workflow)
    }

    @Test func serializationUsesTheStoredKeyOrder() throws {
        let workflow = Fixtures.workflow([.worker(Fixtures.worker("b1"))])
        let text = codec.encodedText(workflow)
        #expect(text.hasPrefix("{\n  \"schemaVersion\": 1,\n  \"id\": \"p1\",\n  \"name\": \"My pipeline\",\n  \"createdAtMs\": 1,"))
        #expect(text.contains("\"kind\": \"worker\",\n      \"name\": \"Step\",\n      \"prompt\": \"Do the thing\""))
        #expect(!text.contains("restartEachIteration"))
    }

    @Test(arguments: [JSONValue.null, .number(42), .string("string"), .array([])])
    func nonObjectsAreRejected(value: JSONValue) {
        #expect(codec.decode(value) == nil)
    }

    @Test func schemaVersionMustBeOne() throws {
        var root = try object(Fixtures.threeStep())
        root["schemaVersion"] = nil
        #expect(codec.decode(.object(root)) == nil)
        root["schemaVersion"] = .number(99)
        #expect(codec.decode(.object(root)) == nil)
    }

    @Test func unknownModelsAreKeptButEmptyOnesAndBadEffortsAreNot() throws {
        let workflow = Fixtures.workflow([.worker(Fixtures.worker("b1"))])
        let future = try withFirstBlock(workflow) { $0["model"] = .string("claude-opus-7") }
        #expect(codec.decode(future).map { if case let .worker(worker) = $0.blocks[0] { return worker.model.rawValue } else { return "" } } == "claude-opus-7")
        #expect(codec.decode(try withFirstBlock(workflow) { $0["model"] = .string("") }) == nil)
        #expect(codec.decode(try withFirstBlock(workflow) { $0["effort"] = .string("transcend") }) == nil)
        #expect(codec.decode(try withFirstBlock(workflow) { $0["kind"] = .string("supervisor") }) == nil)
    }

    @Test func invalidBlockFieldsRejectTheWholeWorkflow() throws {
        let loop = Fixtures.workflow([.loop(LoopBlock(id: "l", name: "L", loopBackToBlockID: "x", goal: "g", maxIterations: 2, evaluatorModel: .accountDefault))])
        #expect(codec.decode(try withFirstBlock(loop) { $0["maxIterations"] = .number(0) }) == nil)
        #expect(codec.decode(try withFirstBlock(loop) { $0["maxIterations"] = .number(1.5) }) == nil)
        #expect(codec.decode(try withFirstBlock(loop) { $0["loopBackToBlockId"] = nil }) == nil)
        #expect(codec.decode(try withFirstBlock(loop) { $0["loopBackToBlockId"] = .null }) != nil)

        let script = Fixtures.workflow([Fixtures.script("s1")])
        #expect(codec.decode(try withFirstBlock(script) { $0["code"] = nil }) == nil)
        #expect(codec.decode(try withFirstBlock(script) { $0["outputVar"] = .number(3) }) == nil)
        #expect(codec.decode(try withFirstBlock(script) { $0["outputVar"] = nil }) != nil)

        let http = Fixtures.workflow([Self.everyKind[4]])
        #expect(codec.decode(try withFirstBlock(http) { $0["method"] = .string("TRACE") }) == nil)
        #expect(codec.decode(try withFirstBlock(http) { $0["headers"] = .array([.object(JSONObject([("name", .string("x"))]))]) }) == nil)

        let wait = Fixtures.workflow([Self.everyKind[8]])
        #expect(codec.decode(try withFirstBlock(wait) { $0["durationMs"] = .number(-5) }) == nil)

        let input = Fixtures.workflow([Self.everyKind[15]])
        #expect(codec.decode(try withFirstBlock(input) { $0["columns"] = nil }) == nil)
        #expect(codec.decode(try withFirstBlock(input) { $0["message"] = nil }) == nil)
        #expect(codec.decode(try withFirstBlock(input) { object in
            var column = object["columns"]!.arrayValue![0].objectValue!
            column["type"] = .string("phone")
            object["columns"] = .array([.object(column)])
        }) == nil)
    }

    @Test func poolConcurrencyIsClampedAndRequired() throws {
        let pool = Fixtures.workflow([Fixtures.pool()])
        func concurrency(_ value: JSONValue?) throws -> Int? {
            guard case let .pool(block)? = codec.decode(try withFirstBlock(pool) { $0["concurrency"] = value })?.blocks.first else { return nil }
            return block.concurrency
        }
        #expect(try concurrency(.number(999)) == 20)
        #expect(try concurrency(.number(0)) == 1)
        #expect(try concurrency(.number(2.5)) == 3)
        #expect(try concurrency(nil) == nil)
    }

    @Test func triggersAreForgiving() throws {
        func triggers(_ raw: String) throws -> [WorkflowTrigger] {
            let text = #"{"schemaVersion":1,"id":"p","name":"P","createdAtMs":1,"updatedAtMs":2,"blocks":[],"triggers":\#(raw)}"#
            return try #require(codec.decode(try parser.parse(text))).triggers
        }
        #expect(try triggers(#"[{"kind":"schedule","intervalMs":90000,"enabled":true}]"#) == [.schedule(recurrence: .interval(everyMs: 90_000), isEnabled: true)])
        #expect(try triggers(#"[{"kind":"schedule","intervalMs":0},{"kind":"schedule","intervalMs":5000},{"kind":"webhook","enabled":true}]"#)
            == [.schedule(recurrence: .interval(everyMs: 5_000), isEnabled: true)])
        #expect(try triggers(#"[{"kind":"schedule","recurrence":{"type":"weekly","weekdays":[1.5],"atMinute":540}}]"#).isEmpty)
        #expect(try triggers(#"[{"kind":"schedule","recurrence":{"type":"monthly","day":1.5,"atMinute":540}}]"#).isEmpty)
        #expect(try triggers(#"[{"kind":"schedule","recurrence":{"type":"interval","everyMs":1.7976931348623157e308}},{"kind":"schedule","recurrence":{"type":"interval","everyMs":1.5}}]"#).isEmpty)
        #expect(try triggers(#"[{"kind":"schedule","recurrence":{"type":"daily","atMinute":2000.4}}]"#) == [.schedule(recurrence: .daily(atMinute: 1_439), isEnabled: true)])
        #expect(try triggers(#""nope""#).isEmpty)
        var root = try object(Fixtures.threeStep())
        root["triggers"] = nil
        #expect(codec.decode(.object(root))?.triggers == [])
    }

    @Test func decodingArbitraryJSONNeverTraps() {
        var generator = SeededGenerator(seed: 0xC0FFEE)
        let runs = WorkflowRunStateCodec()
        for _ in 0..<1_000 {
            let value = generator.jsonValue(depth: 0)
            _ = codec.decode(value)
            _ = runs.decode(value)
        }
        #expect(Bool(true))
    }
}
