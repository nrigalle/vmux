import Testing
@testable import CmuxTrace

@Suite("Engine steps", .timeLimit(.minutes(1)))
@MainActor
struct EngineStepTests {
    @Test func aScriptRunsWithTheRunVariablesAndKeepsItsTrimmedOutput() async throws {
        let harness = try EngineHarness()
        harness.steps.scriptResult = WorkflowScriptResult(exitCode: 0, standardOutput: "  built v2\n", standardError: "warning: slow")
        let final = try await harness.run(
            [Fixtures.scriptBlock("build", code: "make ${vars.target} HOME=${HOME} ${target}", outputVar: "artifact")],
            variables: ["target": "release"]
        )
        let call = try #require(harness.steps.scripts.first)
        // Code is interpolated strictly: shell references and bare names stay as written.
        #expect(call.code == "make release HOME=${HOME} ${target}")
        #expect(call.variables == ["target": "release"])
        #expect(call.workingDirectory == EngineHarness.folder)
        #expect(call.interpreter == .bash)
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "built v2")
        #expect(final.variables["artifact"] == "built v2")
    }

    @Test(arguments: [
        ("boom\n", "partial", "Script exited with code 2: boom"),
        ("  ", " partial ", "Script exited with code 2: partial"),
        ("", "", "Script exited with code 2")
    ])
    func aFailingScriptFailsWithItsMostTellingOutput(standardError: String, standardOutput: String, reason: String) async throws {
        let harness = try EngineHarness()
        harness.steps.scriptResult = WorkflowScriptResult(exitCode: 2, standardOutput: standardOutput, standardError: standardError)
        let final = try await harness.run([Fixtures.scriptBlock("build", code: "make", outputVar: "artifact")])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == reason)
        #expect(final.variables["artifact"] == nil)
    }

    @Test func anHTTPStepSendsItsInterpolatedRequest() async throws {
        let harness = try EngineHarness()
        harness.steps.response = WorkflowHTTPResult(status: 399, body: "{\"ok\":true}")
        let final = try await harness.run(
            [Fixtures.http("call", url: "https://api.test/items/${vars.id}", outputVar: "reply")],
            variables: ["id": "42", "token": "t0k"]
        )
        #expect(harness.steps.requests == [ScriptedStepRunner.Request(
            method: .post,
            url: "https://api.test/items/42",
            headers: [HTTPBlock.Header(name: "Authorization", value: "Bearer t0k")],
            body: "{\"id\":\"42\"}"
        )])
        #expect(final.status == .completed)
        #expect(final.variables["reply"] == "{\"ok\":true}")
    }

    @Test func anHTTPErrorStatusFailsTheStep() async throws {
        let harness = try EngineHarness()
        harness.steps.response = WorkflowHTTPResult(status: 400, body: "bad")
        let final = try await harness.run([Fixtures.http("call", url: "https://api.test/items/${vars.id}", outputVar: "reply")], variables: ["id": "42"])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "HTTP POST https://api.test/items/42 returned 400")
    }

    @Test func fileStepsWriteAndReadInsideTheRunFolder() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([
            Fixtures.file("save", operation: .write, path: "out/${vars.name}.txt", content: "Hello ${vars.name}", outputVar: "saved"),
            Fixtures.file("load", operation: .read, path: "${vars.saved}", content: "", outputVar: "loaded")
        ], variables: ["name": "Ada"])
        #expect(harness.steps.files == ["out/Ada.txt": "Hello Ada"])
        #expect(final.variables["saved"] == "out/Ada.txt")
        #expect(final.variables["loaded"] == "Hello Ada")
        #expect(harness.steps.fileRoots == [EngineHarness.folder, EngineHarness.folder])
    }

    @Test func aStepErrorFailsTheStepWithItsReason() async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([Fixtures.file("load", operation: .read, path: "missing.txt", content: "", outputVar: nil)])
        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "Could not read \"missing.txt\".")
    }

    @Test(arguments: [
        ("no", [BlockStatus.done, .skipped, .done], "false", ["report"]),
        ("yes", [BlockStatus.done, .done, .done], "true", ["fix", "report"])
    ])
    func aFalseConditionSkipsToItsRejoinBlock(flag: String, statuses: [BlockStatus], output: String, started: [String]) async throws {
        let harness = try EngineHarness()
        let final = try await harness.run([
            Fixtures.condition("check", expression: "${vars.flag} == yes", skipTo: "report"),
            Fixtures.named("fix", "Fix", prompt: "Fix"),
            Fixtures.named("report", "Report", prompt: "Report")
        ], variables: ["flag": flag])
        #expect(final.status == .completed)
        #expect(final.blocks.map(\.status) == statuses)
        #expect(final.blocks[0].output == output)
        #expect(harness.sessions.requests.map(\.blockID) == started)
    }

    @Test func aWaitSleepsItsDurationThenReportsIt() async throws {
        let harness = try EngineHarness()
        let first = try await harness.start([Fixtures.wait("pause", durationMs: 1_500.5)])
        await harness.until { harness.sleeper.pendingCount == 1 }
        #expect(harness.sleeper.requested == [.milliseconds(1_500.5)])
        #expect(try await harness.saved(first.runID).blocks[0].status == .running)

        harness.sleeper.wakeAll()
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "Waited 1500.5ms")
    }

    @Test func aWaitBeyondTheTimerLimitSleepsTheLongestWait() async throws {
        let harness = try EngineHarness()
        let first = try await harness.start([Fixtures.wait("pause", durationMs: 1e30)])
        await harness.until { harness.sleeper.pendingCount == 1 }
        #expect(harness.sleeper.requested == [.milliseconds(WorkflowEngine.longestWaitMs)])
        harness.sleeper.wakeAll()
        await harness.engine.waitUntilIdle()
        #expect(try await harness.saved(first.runID).blocks[0].output == "Waited 1e+30ms")
    }

    @Test func stopCutsAWaitShort() async throws {
        let harness = try EngineHarness()
        let first = try await harness.start([Fixtures.wait("pause", durationMs: 3_600_000), Fixtures.named("after", "After", prompt: "After")])
        await harness.until { harness.sleeper.pendingCount == 1 }
        await harness.engine.stop(runID: first.runID)

        #expect(harness.sleeper.cancelled == 1)
        let final = try await harness.saved(first.runID)
        #expect(final.status == .interrupted)
        #expect(final.blocks.map(\.status) == [.interrupted, .interrupted])
        #expect(final.blocks[0].output == nil)
        #expect(harness.sessions.requests.isEmpty)
        #expect(await harness.engine.activeRunID == nil)
    }

    @Test func scriptOutputReachesTheRunAtMostOncePerInterval() async throws {
        let harness = try EngineHarness()
        harness.steps.holdsScripts = true
        harness.steps.scriptResult = WorkflowScriptResult(exitCode: 0, standardOutput: "built", standardError: "")
        let first = try await harness.start([Fixtures.scriptBlock("build", code: "make", outputVar: nil)])
        await harness.until { harness.steps.isScriptRunning }
        let log = try #require(harness.steps.scripts.first?.log)
        var updates = await harness.engine.updates().makeAsyncIterator()
        let running = await updates.next()
        #expect(running?.blocks[0].logTail == "")

        log("compiling\n")
        await harness.until { harness.sleeper.pendingCount == 1 }
        log("linking\n")
        log("signing\n")
        // Nothing is saved until the interval ends; run files leave an empty log out.
        #expect(try await harness.saved(first.runID).blocks[0].logTail == nil)

        harness.sleeper.wakeAll()
        let flushed = await updates.next()
        #expect(flushed?.blocks[0].logTail == "compiling\nlinking\nsigning\n")
        #expect(try await harness.saved(first.runID).blocks[0].logTail == "compiling\nlinking\nsigning\n")

        // Output after a flush waits for the next interval; what is left when the script ends is kept.
        log("done\n")
        await harness.until { harness.sleeper.pendingCount == 1 }
        harness.steps.finishScript()
        await harness.engine.waitUntilIdle()
        await harness.until { harness.sleeper.cancelled == 1 }

        let final = try await harness.saved(first.runID)
        #expect(final.blocks[0].logTail == "compiling\nlinking\nsigning\ndone\n")
        #expect(final.blocks[0].output == "built")
        #expect(harness.sleeper.requested == [.milliseconds(500), .milliseconds(500)])
    }

    @Test func anApprovalPausesTheRunUntilItIsApproved() async throws {
        let harness = try EngineHarness()
        let paused = try await harness.run([
            Fixtures.named("build", "Build", prompt: "Build it"),
            Fixtures.approval("gate", message: "Ship ${vars.version}?"),
            Fixtures.named("ship", "Ship", prompt: "Ship it")
        ], variables: ["version": "2.0"])

        #expect(paused.status == .pausedNeedsInput)
        #expect(paused.blocks.map(\.status) == [.done, .stuck, .pending])
        #expect(paused.blocks[1].stuckReason == "Ship 2.0?")
        #expect(await harness.engine.activeRunID == nil)
        #expect(harness.sessions.events.last == .endedSessions(paused.runID))
        await #expect(throws: WorkflowEngineError.notAwaitingApproval(blockID: "ship")) {
            try await harness.engine.approve(runID: paused.runID, blockID: "ship")
        }

        let approved = try await harness.engine.approve(runID: paused.runID, blockID: "gate")
        #expect(approved.blocks[1].status == .done)
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(paused.runID)
        #expect(final.status == .completed)
        #expect(final.blocks.map(\.status) == [.done, .done, .done])
        #expect(final.blocks[1].output == "approved")
        #expect(harness.sessions.requests.map(\.blockID) == ["build", "ship"])
    }

    @Test func anApprovalWhoseMessageIsEmptyShowsTheDefault() async throws {
        let harness = try EngineHarness()
        let paused = try await harness.run([Fixtures.approval("gate", message: "${vars.note}")])
        #expect(paused.blocks[0].stuckReason == ApprovalBlock.defaultMessage)
    }

    @Test func anInputStepPausesUntilItsTableIsSubmitted() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [.answer("summary")] }
        let paused = try await harness.run([
            Fixtures.input("leads", outputVar: "rows"),
            Fixtures.llm("sum", prompt: "Summarize ${vars.rows}")
        ])
        #expect(paused.status == .pausedNeedsInput)
        #expect(paused.blocks[0].stuckReason == "List the leads")
        await #expect(throws: WorkflowEngineError.inputRejected("Row 1, \"Site\" is required.")) {
            try await harness.engine.submitInput(runID: paused.runID, blockID: "leads", rows: [["tier": "gold"]])
        }

        _ = try await harness.engine.submitInput(runID: paused.runID, blockID: "leads", rows: [["site": "a.com", "tier": "gold"], ["site": "b.com"]])
        await harness.engine.waitUntilIdle()
        let final = try await harness.saved(paused.runID)
        let table = "{\"site\":\"a.com\",\"tier\":\"gold\"}\n{\"site\":\"b.com\",\"tier\":\"\"}"
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == table)
        #expect(final.variables["rows"] == table)
        #expect(harness.sessions.requests.map(\.prompt) == ["Summarize \(table)"])
    }
}
