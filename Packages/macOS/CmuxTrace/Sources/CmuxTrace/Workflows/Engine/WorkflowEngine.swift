public import Foundation

/// Runs workflows, one at a time: dispatches each block's Claude sessions and steps in order, and keeps
/// the run state saved and streamed as it changes.
///
/// Port of Claude Trace's run engine. Every change goes through a ``WorkflowRunState`` reducer, is saved
/// to the ``WorkflowRunStore`` and only then sent to ``updates()`` subscribers, so a state a subscriber
/// sees is already on disk. Blocks run in a task the engine owns; ``stop(runID:)`` cancels it, which ends
/// every wait, step and session of the run. Sessions never idle between steps: each is disposed as soon
/// as its step no longer needs it and resumed by id when a later turn does.
///
/// A run that reaches an approval or input step pauses and leaves the engine idle; ``approve(runID:blockID:)``
/// and ``submitInput(runID:blockID:rows:)`` continue it from its saved state.
///
/// ```swift
/// let engine = WorkflowEngine(sessionRunner: runner, stepRunner: steps, runStore: store)
/// let run = try await engine.start(workflow, workingDirectory: folder, variables: [:])
/// for await state in await engine.updates() { render(state) }
/// ```
public actor WorkflowEngine {
    /// Judged turns a parallel worker gets before one that keeps needing input fails its block.
    static let maxParallelWorkerTurns = 12
    /// Shortest time between two saves of a script's output.
    static let logFlushInterval = Duration.milliseconds(500)
    /// Longest wait a wait block sleeps, 100 years: the system timer cannot hold a much later deadline.
    static let longestWaitMs = 100 * 365 * 24 * 3_600 * 1_000.0
    /// Why an unattended turn fails when Claude asks for a permission nobody will give.
    static let unattendedPermissionReason = "Claude hit a permission prompt this unattended step cannot answer."

    let sessionRunner: any WorkflowSessionRunner
    let stepRunner: any WorkflowStepRunner
    let runStore: WorkflowRunStore
    let permissionMode: ClaudePermissionMode
    let now: @Sendable () -> Date
    let sleep: @Sendable (Duration) async throws -> Void

    /// The run being driven; nil when the engine is idle.
    var run: ActiveWorkflowRun?
    /// Subscribers of ``updates()``.
    var subscribers: [UUID: AsyncStream<WorkflowRunState>.Continuation] = [:]
    /// The latest save; each save waits for the previous one, so states land on disk in order.
    var lastSave: Task<Void, Never>?
    /// Callers of ``waitUntilIdle()``, resumed when the active run ends or when they are cancelled.
    var idleWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var drives = 0

    /// Creates an engine.
    /// - Parameters:
    ///   - sessionRunner: Starts and judges the Claude sessions of runs.
    ///   - stepRunner: Runs script, HTTP and file steps.
    ///   - runStore: Where run states are saved.
    ///   - permissionMode: Permission mode of every session; bypass by default, which the app passes to
    ///     Claude as `--dangerously-skip-permissions`.
    ///   - now: Clock for run timestamps.
    public init(
        sessionRunner: any WorkflowSessionRunner,
        stepRunner: any WorkflowStepRunner,
        runStore: WorkflowRunStore,
        permissionMode: ClaudePermissionMode = .bypassPermissions,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(
            sessionRunner: sessionRunner,
            stepRunner: stepRunner,
            runStore: runStore,
            permissionMode: permissionMode,
            now: now,
            sleep: { try await Task.sleep(for: $0) }
        )
    }

    /// Creates an engine whose wait blocks and log flushes sleep through `sleep`, so tests control time.
    init(
        sessionRunner: any WorkflowSessionRunner,
        stepRunner: any WorkflowStepRunner,
        runStore: WorkflowRunStore,
        permissionMode: ClaudePermissionMode,
        now: @escaping @Sendable () -> Date,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.sessionRunner = sessionRunner
        self.stepRunner = stepRunner
        self.runStore = runStore
        self.permissionMode = permissionMode
        self.now = now
        self.sleep = sleep
    }

    /// The id of the run being driven, nil when idle. A run paused on an approval or input step is not
    /// active; one waiting on a question inside a session is.
    public var activeRunID: String? { run?.runID }

    /// The active run's states: the current one first, then every change, until the stream is dropped.
    /// Only the newest state is buffered, so a slow reader skips intermediate states, never the latest.
    public func updates() -> AsyncStream<WorkflowRunState> {
        let (stream, continuation) = AsyncStream<WorkflowRunState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        if let current = run?.published { continuation.yield(current) }
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    /// Starts a run of `workflow` and returns its first state; blocks then run in the background.
    /// - Parameters:
    ///   - workflow: The workflow, frozen into the run.
    ///   - workingDirectory: Folder every session and step works in, pinned for resumes.
    ///   - variables: Run variables available from the first block.
    /// - Throws: ``WorkflowEngineError/runAlreadyActive(runID:)`` or ``WorkflowEngineError/invalidWorkflow(_:)``.
    public func start(_ workflow: Workflow, workingDirectory: String, variables: [String: String]) async throws -> WorkflowRunState {
        try await ensureIdle()
        let problems = WorkflowValidator().errors(in: workflow)
        guard problems.isEmpty else { throw WorkflowEngineError.invalidWorkflow(problems) }
        let startedAtMs = nowMs
        let runID = WorkflowIdentifiers().runID(startedAtMs: startedAtMs, randomFraction: Double.random(in: 0..<1))
        var state = WorkflowRunState(starting: workflow, runID: runID, startedAtMs: startedAtMs, cwd: workingDirectory)
        state.variables = variables
        return try await launch(state, workingDirectory: workingDirectory)
    }

    /// Stops a run: its task is cancelled, its sessions end, and every unfinished block becomes
    /// interrupted. Returns once the run is fully stopped, or early when the calling task is cancelled.
    /// A run paused on an approval or input step, which holds no session, is marked interrupted in the store.
    public func stop(runID: String) async {
        guard let current = run, current.runID == runID else {
            await interruptPausedRun(runID)
            return
        }
        current.task?.cancel()
        await sessionRunner.endSessions(ofRun: runID)
        if run?.drive == current.drive, let status = run?.state.status, status == .running || status == .pausedNeedsInput {
            update { $0.applyInterrupted(at: nowMs) }
            await commit()
        }
        await waitUntilIdle()
    }

    /// Approves the approval step a paused run waits on, then continues the run.
    /// - Throws: ``WorkflowEngineError`` when a run is active, the run is missing, or it does not wait on
    ///   this approval step.
    public func approve(runID: String, blockID: String) async throws -> WorkflowRunState {
        try await ensureIdle()
        var state = try await storedRun(runID)
        guard state.status == .pausedNeedsInput, state.approvalAwaitingPerson == blockID else {
            throw WorkflowEngineError.notAwaitingApproval(blockID: blockID)
        }
        let workingDirectory = try pinnedFolder(of: state)
        state.applyApprovalApproved(blockID: blockID, at: nowMs)
        return try await launch(state, workingDirectory: workingDirectory)
    }

    /// Answers the input step a paused run waits on with a table, then continues the run.
    /// - Parameter rows: Cells by column key, one dictionary per row, as the table editor produces them.
    /// - Throws: ``WorkflowEngineError/inputRejected(_:)`` when a row breaks the columns' rules, or another
    ///   ``WorkflowEngineError`` when the run cannot take this table.
    public func submitInput(runID: String, blockID: String, rows: [[String: String]]) async throws -> WorkflowRunState {
        try await ensureIdle()
        var state = try await storedRun(runID)
        guard state.status == .pausedNeedsInput, state.inputAwaitingPerson == blockID,
              case let .input(definition)? = state.workflowSnapshot.block(withID: blockID)
        else { throw WorkflowEngineError.notAwaitingInput(blockID: blockID) }
        let workingDirectory = try pinnedFolder(of: state)
        switch InputRowNormalizer().normalize(rows, for: definition) {
        case let .failure(rejection):
            throw WorkflowEngineError.inputRejected(rejection.message)
        case let .success(normalized):
            state.applyInputSubmitted(blockID: blockID, rows: normalized, at: nowMs)
            return try await launch(state, workingDirectory: workingDirectory)
        }
    }

    /// Runs a failed run again from its first block, keeping its id, name, folder, submitted tables and
    /// the variables it was started with.
    public func rerun(runID: String) async throws -> WorkflowRunState {
        try await ensureIdle()
        let failed = try await storedRun(runID)
        guard failed.status == .failed else { throw WorkflowEngineError.runNotFailed(runID: runID) }
        let workingDirectory = try pinnedFolder(of: failed)
        var state = failed
        state.applyRerunAll(at: nowMs)
        // Variables no block writes can only come from the start; a rerun keeps them as it keeps tables.
        let written = Set(failed.workflowSnapshot.blocks.compactMap(\.outputVariable))
        for (name, value) in failed.variables where !written.contains(name) {
            state.setVariable(name, to: value)
        }
        return try await launch(state, workingDirectory: workingDirectory)
    }

    /// Continues an interrupted run: finished blocks stay finished, and workers, loops and parallel
    /// blocks resume the conversations they had.
    public func resumeInterrupted(runID: String) async throws -> WorkflowRunState {
        try await ensureIdle()
        var state = try await storedRun(runID)
        guard state.status == .interrupted else { throw WorkflowEngineError.runNotInterrupted(runID: runID) }
        let workingDirectory = try pinnedFolder(of: state)
        state.applyResumeInterrupted()
        return try await launch(state, workingDirectory: workingDirectory)
    }

    /// Brings a live session of the active run forward so a person can answer it: the one serving the
    /// block's slot while it runs, else the open session of the agent conversation that served it.
    /// - Parameters:
    ///   - runID: The active run.
    ///   - blockID: The top-level block the session serves.
    ///   - sub: Which of the block's sessions: its own, a parallel worker's, the merger's or a pool item's.
    /// - Returns: False when no such session is live; the caller may then open the session by id instead.
    @discardableResult
    public func reveal(runID: String, blockID: String, sub: WorkflowSessionSlot = .main) async -> Bool {
        guard let current = run, current.runID == runID else { return false }
        let key = WorkflowSessionKey(blockID: blockID, slot: sub)
        let instance = current.agentSteps[key] ?? current.state.workflowSnapshot.block(withID: blockID)?.agentInstance(for: sub)
        guard let session = current.sessions[key] ?? instance.flatMap({ current.agents[$0]?.session }) else { return false }
        await session.reveal()
        return true
    }

    /// Returns once no run is active, after the last one ended its sessions, or early when the calling
    /// task is cancelled.
    public func waitUntilIdle() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                if run == nil || Task.isCancelled {
                    waiter.resume()
                } else {
                    idleWaiters[id] = waiter
                }
            }
        } onCancel: {
            Task { await self.resumeIdleWaiter(id) }
        }
    }

    /// Throws when a run is active; a run that only ends its sessions is waited for instead, so a new
    /// request right after a run finished is not refused.
    private func ensureIdle() async throws {
        while let current = run {
            guard current.isFinishing, let task = current.task else {
                throw WorkflowEngineError.runAlreadyActive(runID: current.runID)
            }
            await task.value
        }
    }

    /// Makes `state` the active run, saves and publishes it, and starts dispatching its blocks.
    private func launch(_ state: WorkflowRunState, workingDirectory: String) async throws -> WorkflowRunState {
        try await ensureIdle()
        drives += 1
        let drive = drives
        run = ActiveWorkflowRun(drive: drive, workingDirectory: workingDirectory, state: state)
        run?.task = Task { await self.drive(drive) }
        await commit()
        return state
    }

    private func storedRun(_ runID: String) async throws -> WorkflowRunState {
        guard let state = await runStore.run(id: runID) else { throw WorkflowEngineError.runNotFound(runID: runID) }
        return state
    }

    private func pinnedFolder(of state: WorkflowRunState) throws -> String {
        guard let cwd = state.cwd else { throw WorkflowEngineError.missingWorkingDirectory(runID: state.runID) }
        return cwd
    }

    /// Stop on a run the engine does not drive: one paused on an approval or input step holds no
    /// session, so it only needs to be marked interrupted.
    private func interruptPausedRun(_ runID: String) async {
        guard var paused = await runStore.run(id: runID), paused.status == .pausedNeedsInput, run?.runID != runID else { return }
        paused.applyInterrupted(at: nowMs)
        await save(paused)
    }

    private func resumeIdleWaiter(_ id: UUID) {
        idleWaiters.removeValue(forKey: id)?.resume()
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }
}
