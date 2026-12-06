/// Serializes a pool's judgements: one judge session at a time, callers served in arrival order.
///
/// A value kept in the engine actor, whose isolation makes each mutation atomic. A caller that finds the
/// turn taken parks as a continuation; ending a turn hands it straight to the longest-waiting caller, so
/// the turn is never free while someone waits. At most one caller per pool drain waits, so the queue
/// stays within the pool's concurrency.
struct JudgeTurnQueue {
    private var isTaken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Takes the turn when nobody holds it; false means the caller must ``enqueue(_:)`` and wait.
    mutating func takeIfFree() -> Bool {
        guard !isTaken else { return false }
        isTaken = true
        return true
    }

    /// Parks a caller until the turn is handed to it.
    mutating func enqueue(_ waiter: CheckedContinuation<Void, Never>) {
        waiting.append(waiter)
    }

    /// Ends the current turn: returns the next caller, who now holds the turn and must be resumed, or
    /// frees the turn when nobody waits.
    mutating func handOver() -> CheckedContinuation<Void, Never>? {
        guard !waiting.isEmpty else {
            isTaken = false
            return nil
        }
        return waiting.removeFirst()
    }
}
