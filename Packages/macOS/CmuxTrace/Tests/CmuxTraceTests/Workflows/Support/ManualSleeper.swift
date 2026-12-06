/// The engine's sleep in tests: each sleep lasts until the test wakes it, and a Stop cancels it.
@MainActor
final class ManualSleeper {
    /// Durations asked for, in order.
    private(set) var requested: [Duration] = []
    /// Sleeps that ended by cancellation.
    private(set) var cancelled = 0
    private let conditions: ConditionWaiter
    private var sleeping: [Int: CheckedContinuation<Bool, Never>] = [:]

    init(conditions: ConditionWaiter) {
        self.conditions = conditions
    }

    /// Sleeps not woken or cancelled yet.
    var pendingCount: Int { sleeping.count }

    /// Suspends until ``wakeAll()``; throws `CancellationError` when the calling task is cancelled.
    func sleep(for duration: Duration) async throws {
        let id = requested.count
        requested.append(duration)
        let woken = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    sleeping[id] = continuation
                }
                conditions.changed()
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, woken: false) }
        }
        guard woken else {
            cancelled += 1
            conditions.changed()
            throw CancellationError()
        }
    }

    /// Ends every pending sleep as if its time had passed.
    func wakeAll() {
        for id in sleeping.keys.sorted() {
            finish(id, woken: true)
        }
    }

    private func finish(_ id: Int, woken: Bool) {
        sleeping.removeValue(forKey: id)?.resume(returning: woken)
    }
}
