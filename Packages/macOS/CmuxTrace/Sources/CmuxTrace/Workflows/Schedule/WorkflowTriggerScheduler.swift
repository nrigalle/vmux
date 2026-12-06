public import Foundation

/// Starts workflows on their schedules while the app runs: one timer per enabled schedule trigger,
/// re-armed after each start. ``reconcile(_:)`` adds, re-times and drops timers to match the saved
/// workflows.
///
/// Timers aim at wall-clock deadlines and look at the clock at least once a minute, so a Mac that
/// slept past a start runs the workflow once when it wakes, not once per missed start, and a clock
/// change moves the next start with it.
public actor WorkflowTriggerScheduler {
    /// Longest sleep between two looks at the clock.
    public static let maxSleep: Duration = .seconds(60)

    /// A running timer and the recurrence it follows.
    private struct Timer {
        let recurrence: ScheduleRecurrence
        let task: Task<Void, Never>
    }

    private let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let start: @Sendable (_ workflowID: String) async -> Void
    private var timers: [String: Timer] = [:]

    /// Creates a scheduler with no timers.
    /// - Parameters:
    ///   - timeZone: Zone of daily, weekly and monthly starts.
    ///   - now: Clock, injectable for tests.
    ///   - sleep: Waits a duration, throwing when cancelled; injectable for tests.
    ///   - start: Starts a workflow; called when a trigger fires.
    public init(
        timeZone: TimeZone,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        start: @escaping @Sendable (_ workflowID: String) async -> Void
    ) {
        self.timeZone = timeZone
        self.now = now
        self.sleep = sleep
        self.start = start
    }

    /// Matches the timers to the enabled, valid schedule triggers of `workflows`. A trigger whose
    /// recurrence did not change keeps its timer and its next start.
    public func reconcile(_ workflows: [Workflow]) {
        var wanted: Set<String> = []
        for workflow in workflows {
            for (index, trigger) in workflow.triggers.enumerated() {
                guard case let .schedule(recurrence, isEnabled) = trigger, isEnabled, recurrence.isValid else { continue }
                let key = "\(workflow.id)::\(index)"
                wanted.insert(key)
                if timers[key]?.recurrence == recurrence { continue }
                timers[key]?.task.cancel()
                timers[key] = Timer(recurrence: recurrence, task: arm(workflowID: workflow.id, recurrence: recurrence))
            }
        }
        for (key, timer) in timers where !wanted.contains(key) {
            timer.task.cancel()
            timers[key] = nil
        }
    }

    /// Cancels every timer.
    public func stop() {
        timers.values.forEach { $0.task.cancel() }
        timers.removeAll()
    }

    /// Workflows with a live timer, for tests and diagnostics.
    var armedKeys: Set<String> {
        Set(timers.keys)
    }

    private func arm(workflowID: String, recurrence: ScheduleRecurrence) -> Task<Void, Never> {
        let now = self.now
        let sleep = self.sleep
        let start = self.start
        let timeZone = self.timeZone
        return Task {
            func milliseconds() -> Double { now().timeIntervalSince1970 * 1_000 }
            var fireAt = milliseconds() + recurrence.nextDelayMilliseconds(after: milliseconds(), in: timeZone)
            while !Task.isCancelled {
                let wait = Duration.milliseconds(Int64(max(1, fireAt - milliseconds())))
                do {
                    try await sleep(min(wait, Self.maxSleep))
                } catch {
                    return
                }
                let current = milliseconds()
                guard current >= fireAt else { continue }
                await start(workflowID)
                fireAt = current + recurrence.nextDelayMilliseconds(after: current, in: timeZone)
            }
        }
    }
}
