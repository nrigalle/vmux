import Foundation

extension WorkflowEngine {
    /// Current time, epoch milliseconds, the unit of every run timestamp.
    var nowMs: Double { now().timeIntervalSince1970 * 1_000 }

    /// The run being driven. Blocks only run while their run is active, so a missing run can only mean
    /// the run was stopped under them.
    func activeRun() throws -> ActiveWorkflowRun {
        guard let run else { throw WorkflowEngineStop.interrupted }
        return run
    }

    /// Throws the interruption once Stop cancelled the calling task. Checked after every wait, so no
    /// state changes once a run is stopped.
    func ensureNotStopped() throws {
        if Task.isCancelled { throw WorkflowEngineStop.interrupted }
    }

    /// Applies one reducer to the active run's state; the caller commits.
    func update(_ change: (inout WorkflowRunState) -> Void) {
        run?.update(change)
    }

    /// Saves the active run's state, then sends it to subscribers unless a newer state already went out.
    ///
    /// Publishing after the save means a subscriber never sees a state that is not on disk. When workers
    /// commit concurrently, the version check keeps the stream from going back to an older state.
    func commit() async {
        guard let current = run else { return }
        let snapshot = current.state
        await save(snapshot)
        guard let after = run, after.drive == current.drive, current.version > after.publishedVersion else { return }
        run?.publishedVersion = current.version
        run?.published = snapshot
        for continuation in subscribers.values {
            continuation.yield(snapshot)
        }
    }

    /// Writes `state` once every earlier save has landed. A failed write is dropped: the run goes on and
    /// its next change writes the whole state again.
    func save(_ state: WorkflowRunState) async {
        let previous = lastSave
        let store = runStore
        let write = Task {
            await previous?.value
            try? await store.save(state)
        }
        lastSave = write
        await write.value
    }

    /// Values `${...}` resolves to now: the run folder, the run variables (plus a map or pool item bound
    /// to its variable), and the outputs of finished blocks.
    func interpolation(binding item: (name: String, value: String)? = nil) throws -> InterpolationContext {
        let current = try activeRun()
        var variables = current.state.variables
        if let item { variables[item.name] = item.value }
        return InterpolationContext(workspace: current.workingDirectory, variables: variables, blockOutputs: current.state.blockOutputs)
    }

    /// The sentence a failed step shows for `error`.
    func failureReason(_ error: any Error) -> String {
        switch error {
        case let step as WorkflowStepError: return step.reason
        case let session as WorkflowSessionError: return session.reason
        case let list as WorkflowListSource.TooManyItems: return list.message
        default: return error.localizedDescription
        }
    }
}
