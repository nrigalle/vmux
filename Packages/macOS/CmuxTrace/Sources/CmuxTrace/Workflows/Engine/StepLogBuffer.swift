import os

/// A script's output on its way from the step runner's log callback, called on any thread, to the run
/// state on the engine actor.
///
/// Chunks are appended in call order under a lock. The first chunk after a flush schedules the next one,
/// so output reaches the state, the disk and subscribers at most once per flush interval however chatty
/// the script is. Only the newest ``WorkflowRunState/logTailLimit`` UTF-16 units are held, all a block's
/// log keeps anyway, so a fast script cannot grow the buffer.
final class StepLogBuffer: Sendable {
    private struct Pending: Sendable {
        var text = ""
        var flush: Task<Void, Never>?
        var isClosed = false
    }

    private let pending = OSAllocatedUnfairLock(initialState: Pending())

    /// Appends `chunk`; when no flush is scheduled, `scheduleFlush` starts the one that will take it.
    /// Output after ``close()`` is dropped.
    func append(_ chunk: String, scheduleFlush: @Sendable () -> Task<Void, Never>) {
        pending.withLock { pending in
            guard !pending.isClosed else { return }
            let combined = pending.text + chunk
            let limit = WorkflowRunState.logTailLimit
            pending.text = combined.utf16Length > limit ? combined.utf16Suffix(limit) : combined
            if pending.flush == nil { pending.flush = scheduleFlush() }
        }
    }

    /// Takes the output gathered since the last take; the next chunk schedules a new flush.
    func take() -> String {
        pending.withLock { pending in
            defer {
                pending.text = ""
                pending.flush = nil
            }
            return pending.text
        }
    }

    /// Stops accepting output and cancels the scheduled flush; returns the output not taken yet.
    func close() -> String {
        let (rest, flush) = pending.withLock { pending in
            defer { pending = Pending(isClosed: true) }
            return (pending.text, pending.flush)
        }
        // Cancelled outside the lock: cancellation runs the sleep's handlers synchronously.
        flush?.cancel()
        return rest
    }
}
