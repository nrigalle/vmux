import Testing
@testable import CmuxTrace

@Suite("Engine pools and maps", .timeLimit(.minutes(1)))
@MainActor
struct EnginePoolTests {
    @Test func aPoolNeverRunsMoreSessionsThanItsConcurrency() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        let first = try await harness.start([Fixtures.pool("pool", listVar: "rows", concurrency: 2)], variables: ["rows": "a\nb\nc\nd\ne"])
        await harness.until { harness.sessions.sessions.count == 2 }
        // Let every queued drain act before checking that no third session started.
        _ = await harness.engine.activeRunID
        #expect(harness.sessions.sessions.count == 2)
        let second = try #require(harness.sessions.sessions.first { $0.request.prompt == "Process b" })
        #expect(await harness.engine.reveal(runID: first.runID, blockID: "pool", sub: .poolItem(1)))
        #expect(harness.sessions.events.last == .revealed(second.sessionID))

        // Finish the newest waiting item each time, so items complete out of list order.
        for _ in 0..<5 {
            await harness.until { harness.sessions.sessions.contains { $0.isWaiting } }
            let session = try #require(harness.sessions.sessions.last { $0.isWaiting })
            session.end(.answer("out of \(session.request.prompt)"))
        }
        await harness.engine.waitUntilIdle()

        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "out of Process a\nout of Process b\nout of Process c\nout of Process d\nout of Process e")
        #expect(final.variables["results"] == final.blocks[0].output)
        #expect(harness.sessions.mostSessionsAlive == 2)
        #expect(harness.sessions.sessions.count == 5)
        #expect(harness.sessions.requests.map(\.title).sorted() == (1...5).map { "Drain: item \($0)" })
        #expect(final.blocks[0].sessions.map(\.verdict?.kind) == Array(repeating: .success, count: 5))
        #expect(final.blocks[0].orchestratorSessionID == "judge-5")
    }

    @Test func aPoolJudgesOneItemAtATime() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("done \(request.prompt)")] }
        harness.sessions.verdict = { _ in nil }
        let first = try await harness.start([Fixtures.pool("pool", listVar: "rows", concurrency: 3)], variables: ["rows": "a\nb\nc"])
        await harness.until {
            !harness.sessions.judgeCalls.isEmpty && harness.sessions.sessions.count == 3 && harness.sessions.sessions.allSatisfy { $0.isDisposed }
        }
        // Every item answered and freed its session; once the engine ran what it queued, the two others
        // must still wait for the judge rather than call it.
        _ = await harness.engine.activeRunID
        #expect(harness.sessions.judgeCalls.count == 1)

        for index in 0..<3 {
            await harness.until { harness.sessions.heldJudgementIndices.contains(index) }
            harness.sessions.release(judgement: index, with: .success(summary: "judged \(index)"))
        }
        await harness.engine.waitUntilIdle()

        #expect(harness.sessions.mostJudgementsAtOnce == 1)
        let final = try await harness.saved(first.runID)
        #expect(final.status == .completed)
        #expect(final.blocks[0].output == "done Process a\ndone Process b\ndone Process c")
    }

    @Test func poolFailuresAreReportedTogetherOnceTheListIsDrained() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in
            switch request.prompt {
            case "Process c": return [.ended(.processExited)]
            case "Process d": return [.ended(.needsInput)]
            default: return [.answer("done \(request.prompt)")]
            }
        }
        harness.sessions.verdict = { call in call.goal == "Process b" ? .failed(reason: "b is malformed") : .success(summary: "fine") }
        let final = try await harness.run([Fixtures.pool("pool", listVar: "rows", concurrency: 1)], variables: ["rows": "a\nb\nc\nd"])

        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "3/4 pool workers failed: #2: b is malformed · #3: The Claude process exited before finishing this item. · #4: Hit a permission prompt; pool workers run unattended.")
        #expect(final.blocks[0].sessions.map(\.verdict?.kind) == [.success, .failed, .failed, .needsInput])
        #expect(harness.sessions.judgeCalls.map(\.goal) == ["Process a", "Process b"])
        #expect(final.variables["results"] == nil)
    }

    @Test func aPoolItemThatCannotStartStopsTheOtherItems() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { _ in [] }
        harness.sessions.startFailure = { request in request.prompt == "Process b" ? "No Claude on this machine." : nil }
        let final = try await harness.run([Fixtures.pool("pool", listVar: "rows", concurrency: 2)], variables: ["rows": "a\nb\nc"])

        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "No Claude on this machine.")
        #expect(harness.sessions.requests.map(\.prompt) == ["Process a"])
        #expect(harness.sessions.sessions.allSatisfy { $0.isDisposed })
        #expect(final.blocks[0].sessions.allSatisfy { $0.endedAtMs != nil })
    }

    @Test func aPoolReadsItsListFromARunFolderFile() async throws {
        let harness = try EngineHarness()
        harness.steps.files["leads.txt"] = "x\n\n  y  \n"
        harness.sessions.turns = { request in [.answer("did \(request.prompt)")] }
        let final = try await harness.run([Fixtures.pool("pool", listVar: "leads.txt", concurrency: 2)])

        #expect(final.blocks[0].output == "did Process x\ndid Process y")
        #expect(harness.steps.fileRoots == [EngineHarness.folder])
    }

    @Test func aListAboveTheItemLimitFailsBeforeAnySessionStarts() async throws {
        let harness = try EngineHarness()
        let rows = (1...501).map { "item \($0)" }.joined(separator: "\n")
        let final = try await harness.run([Fixtures.pool("pool", listVar: "rows", concurrency: 4)], variables: ["rows": rows])

        #expect(final.status == .failed)
        #expect(final.blocks[0].failureReason == "This block received 501 items, above the safe limit of 500. Split the list into smaller runs.")
        #expect(harness.sessions.requests.isEmpty)
    }

    @Test func aMapRunsItsItemsOneAfterAnotherInListOrder() async throws {
        let harness = try EngineHarness()
        harness.sessions.turns = { request in [.answer("about \(request.prompt)")] }
        let final = try await harness.run(
            [Fixtures.map("each", listVar: "rows", prompt: "Describe ${item} (${vars.item})", outputVar: "notes")],
            variables: ["rows": "x\ny\nz"]
        )

        #expect(final.status == .completed)
        #expect(harness.sessions.requests.map(\.prompt) == ["Describe x (x)", "Describe y (y)", "Describe z (z)"])
        #expect(harness.sessions.requests.map(\.title) == ["Each: item 1", "Each: item 2", "Each: item 3"])
        #expect(final.blocks[0].output == "about Describe x (x)\nabout Describe y (y)\nabout Describe z (z)")
        #expect(final.variables["notes"] == final.blocks[0].output)
        #expect(final.blocks[0].sessions.count == 3)
        #expect(harness.sessions.judgeCalls.isEmpty)
        #expect(harness.sessions.events == [
            .started("s1"), .disposed("s1"),
            .started("s2"), .disposed("s2"),
            .started("s3"), .disposed("s3"),
            .endedSessions(final.runID)
        ])
    }
}
