/// Suspends test code until a condition on the fakes holds. Fakes call ``changed()`` after every change,
/// which re-checks each pending condition, so tests never poll or sleep. A test cancelled by its time
/// limit stops waiting, so a regression fails the test instead of hanging the run.
@MainActor
final class ConditionWaiter {
    private struct Waiter {
        let holds: @MainActor () -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private var waiters: [Int: Waiter] = [:]
    private var nextID = 0

    /// Returns once `holds` is true, or once the calling task is cancelled.
    func until(_ holds: @escaping @MainActor () -> Bool) async {
        guard !holds() else { return }
        let id = nextID
        nextID += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[id] = Waiter(holds: holds, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor in self.waiters.removeValue(forKey: id)?.continuation.resume() }
        }
    }

    /// Resumes the waiters whose condition now holds.
    func changed() {
        for (id, waiter) in waiters where waiter.holds() {
            waiters[id] = nil
            waiter.continuation.resume()
        }
    }
}
