import Foundation
import os
import Testing
@testable import CmuxTrace

@Suite("Trigger scheduler")
struct TriggerSchedulerTests {
    /// A clock that sleeping moves forward, so timers run in virtual time without waiting.
    private final class VirtualTime: Sendable {
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_900_000_000))
        let starts = OSAllocatedUnfairLock(initialState: [(String, Date)]())

        var now: Date { clock.withLock { $0 } }

        func sleep(_ duration: Duration) async throws {
            try Task.checkCancellation()
            let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            clock.withLock { $0 += seconds }
            await Task.yield()
        }

        func jump(by seconds: TimeInterval) {
            clock.withLock { $0 += seconds }
        }
    }

    private func workflow(_ id: String, _ triggers: [WorkflowTrigger]) -> Workflow {
        Workflow(id: id, name: id, createdAtMs: 0, updatedAtMs: 0, blocks: [], triggers: triggers)
    }

    private func waitForStarts(_ time: VirtualTime, count: Int) async {
        for _ in 0..<10_000 where time.starts.withLock({ $0.count }) < count {
            await Task.yield()
        }
    }

    @Test func intervalsStartOnTheirDeadlinesAndOnlyEnabledValidTriggersArm() async {
        let time = VirtualTime()
        let begin = time.now
        let scheduler = WorkflowTriggerScheduler(timeZone: TimeZone(identifier: "UTC")!, now: { time.now }, sleep: { try await time.sleep($0) }) { id in
            time.starts.withLock { $0.append((id, time.now)) }
        }
        await scheduler.reconcile([
            workflow("every5", [.schedule(recurrence: .interval(everyMs: 300_000), isEnabled: true)]),
            workflow("off", [.schedule(recurrence: .interval(everyMs: 60_000), isEnabled: false)]),
            workflow("broken", [.schedule(recurrence: .daily(atMinute: 5_000), isEnabled: true)]),
        ])
        #expect(await scheduler.armedKeys == ["every5::0"])
        await waitForStarts(time, count: 2)
        let starts = time.starts.withLock { $0 }
        #expect(starts.prefix(2).map(\.0) == ["every5", "every5"])
        #expect(starts.prefix(2).map { $0.1.timeIntervalSince(begin) } == [300, 600])
        await scheduler.stop()
    }

    @Test func reconcilingDropsRemovedTriggersAndKeepsUnchangedOnes() async {
        let time = VirtualTime()
        let scheduler = WorkflowTriggerScheduler(timeZone: TimeZone(identifier: "UTC")!, now: { time.now }, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) }) { _ in }
        let daily = WorkflowTrigger.schedule(recurrence: .daily(atMinute: 540), isEnabled: true)
        await scheduler.reconcile([workflow("a", [daily]), workflow("b", [daily])])
        #expect(await scheduler.armedKeys == ["a::0", "b::0"])
        await scheduler.reconcile([workflow("a", [daily])])
        #expect(await scheduler.armedKeys == ["a::0"])
        await scheduler.reconcile([])
        #expect(await scheduler.armedKeys.isEmpty)
    }

    @Test func aLongSleepMissingSeveralStartsRunsOnce() async {
        let time = VirtualTime()
        let slept = OSAllocatedUnfairLock(initialState: false)
        let scheduler = WorkflowTriggerScheduler(timeZone: TimeZone(identifier: "UTC")!, now: { time.now }, sleep: { duration in
            if !slept.withLock({ $0 }) {
                slept.withLock { $0 = true }
                time.jump(by: 3 * 3_600)
                await Task.yield()
                return
            }
            try await Task.sleep(for: .seconds(3_600))
        }) { id in
            time.starts.withLock { $0.append((id, time.now)) }
        }
        await scheduler.reconcile([workflow("hourly", [.schedule(recurrence: .interval(everyMs: 3_600_000), isEnabled: true)])])
        await waitForStarts(time, count: 1)
        for _ in 0..<1_000 { await Task.yield() }
        #expect(time.starts.withLock { $0.count } == 1)
        await scheduler.stop()
    }
}
