import Foundation
import Testing
@testable import CmuxTrace

@Suite("Run files")
struct RunStateCodecTests {
    private let codec = WorkflowRunStateCodec()
    private let parser = JSONParser()

    private func sample() -> WorkflowRunState {
        var workflow = Fixtures.workflow([.worker(Fixtures.worker("b1", name: "Step one")), Fixtures.parallel()])
        workflow.createdAtMs = 100
        workflow.updatedAtMs = 200
        var state = WorkflowRunState(starting: workflow, runID: "r1", startedAtMs: 500, cwd: "/work/northstar")
        state.name = "My first run"
        state.applyBlockSpawned(blockID: "b1", sessionID: "sess-xyz", promptSent: "Do the thing", at: 510)
        state.applyBlockStopped(blockID: "b1", at: 590)
        state.applyDecision(blockID: "b1", decision: .success(summary: "Done"), at: 590)
        state.applyParallelWorkerSpawned(blockID: "par", workerID: "w1", sessionID: "s-w1", promptSent: "p", at: 600)
        state.applyBlockSessionVerdict(blockID: "b1", sessionID: "sess-xyz", verdict: SessionVerdict(kind: .needsInput, detail: "?"))
        state.applyStepLog(blockID: "b1", chunk: "log")
        state.setVariable("ticket", to: "API-9")
        return state
    }

    private func encoded(_ state: WorkflowRunState) throws -> JSONObject {
        try #require(parser.parse(codec.encodedText(state)).objectValue)
    }

    @Test func runStatesRoundTrip() throws {
        let state = sample()
        #expect(codec.decode(.object(try encoded(state))) == state)
    }

    @Test func versionOneRunsLoadWithoutAFolder() throws {
        var object = try encoded(sample())
        object["schemaVersion"] = .number(1)
        object["cwd"] = nil
        #expect(try #require(codec.decode(.object(object))).cwd == nil)
    }

    @Test func versionTwoRunsMustCarryAFolderOrNull() throws {
        var object = try encoded(sample())
        object["cwd"] = nil
        #expect(codec.decode(.object(object)) == nil)
        object["cwd"] = .string("")
        #expect(codec.decode(.object(object)) == nil)
        object["cwd"] = .null
        #expect(codec.decode(.object(object))?.cwd == nil)
    }

    @Test func missingVariablesAndOutputsDefault() throws {
        var object = try encoded(sample())
        object["variables"] = nil
        var blocks = try #require(object["blocks"]?.arrayValue)
        var first = try #require(blocks[0].objectValue)
        first["output"] = nil
        blocks[0] = .object(first)
        object["blocks"] = .array(blocks)
        let state = try #require(codec.decode(.object(object)))
        #expect(state.variables.isEmpty)
        #expect(state.blocks[0].output == nil)
    }

    @Test func corruptPartsRejectTheWholeRun() throws {
        var object = try encoded(sample())
        var blocks = try #require(object["blocks"]?.arrayValue)
        var first = try #require(blocks[0].objectValue)
        first["status"] = .string("exploding")
        blocks[0] = .object(first)
        object["blocks"] = .array(blocks)
        #expect(codec.decode(.object(object)) == nil)

        var snapshot = try encoded(sample())
        var workflow = try #require(snapshot["pipelineSnapshot"]?.objectValue)
        workflow["schemaVersion"] = .number(3)
        snapshot["pipelineSnapshot"] = .object(workflow)
        #expect(codec.decode(.object(snapshot)) == nil)
    }

    @Test func skippedStatusAndNonStringVariablesAreHandled() throws {
        var object = try encoded(sample())
        var blocks = try #require(object["blocks"]?.arrayValue)
        var first = try #require(blocks[0].objectValue)
        first["status"] = .string("skipped")
        blocks[0] = .object(first)
        object["blocks"] = .array(blocks)
        object["variables"] = .object(JSONObject([("a", .string("x")), ("b", .number(2))]))
        let state = try #require(codec.decode(.object(object)))
        #expect(state.blocks[0].status == .skipped)
        #expect(state.variables == ["a": "x"])
    }
}
