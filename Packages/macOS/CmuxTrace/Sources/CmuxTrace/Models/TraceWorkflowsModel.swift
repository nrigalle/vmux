public import Foundation
public import Observation

/// The workflows and their runs, shared by every window.
///
/// Edits go to a draft until saved; a run starts from the saved workflow, saving the draft first.
/// The engine runs one workflow at a time; its states stream into ``activeRun`` and ``runs``.
@MainActor
@Observable
public final class TraceWorkflowsModel {
    /// Most runs kept in memory, newest first; older ones stay on disk.
    public static let maxRuns = 200

    /// Saved workflows, by name.
    public private(set) var workflows: [Workflow] = []
    /// Runs, newest first.
    public private(set) var runs: [WorkflowRunState] = []
    /// The run the engine is advancing, nil when none.
    public private(set) var activeRun: WorkflowRunState?
    /// Why the last action failed, shown until the next one; nil when it succeeded.
    public private(set) var lastError: String?

    @ObservationIgnored private let store: WorkflowStore
    @ObservationIgnored private let runStore: WorkflowRunStore
    @ObservationIgnored private let engine: WorkflowEngine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var scheduler: WorkflowTriggerScheduler?
    private var drafts: [String: Workflow] = [:]

    private static let foldersKey = "cmuxTrace.workflowFolders"

    /// Creates a stopped model.
    /// - Parameters:
    ///   - store: Saved workflows.
    ///   - runStore: Saved runs.
    ///   - engine: The engine that runs them.
    ///   - defaults: Where each workflow's run folder is remembered.
    ///   - now: Clock, injectable for tests.
    public init(
        store: WorkflowStore,
        runStore: WorkflowRunStore,
        engine: WorkflowEngine,
        defaults: UserDefaults,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.runStore = runStore
        self.engine = engine
        self.defaults = defaults
        self.now = now
    }

    /// Loads workflows and runs, arms their schedules, then follows the engine; calling it again
    /// has no effect.
    public func start() {
        guard updatesTask == nil else { return }
        let engine = self.engine
        scheduler = WorkflowTriggerScheduler(timeZone: .current, now: now) { [weak self] id in
            await self?.runScheduled(id)
        }
        updatesTask = Task { [weak self] in
            await self?.reload()
            for await state in await engine.updates() {
                self?.apply(state)
            }
        }
    }

    /// Stops following the engine and disarms the schedules.
    public func stop() {
        updatesTask?.cancel()
        updatesTask = nil
        let scheduler = self.scheduler
        self.scheduler = nil
        Task { await scheduler?.stop() }
    }

    // MARK: Workflows

    /// The workflow as edited: its draft when it has one, else the saved one.
    public func workflow(_ id: String) -> Workflow? {
        drafts[id] ?? workflows.first { $0.id == id }
    }

    /// Whether the workflow has unsaved edits.
    public func hasChanges(_ id: String) -> Bool {
        drafts[id] != nil
    }

    /// Creates and saves a workflow named `name` with one worker; returns its id.
    public func create(named name: String) async -> String? {
        let createdAtMs = now().timeIntervalSince1970 * 1_000
        let block = WorkflowBlockTemplate().block(.worker, now: now()) { Double.random(in: 0..<1) }
        let workflow = Workflow(
            id: WorkflowIdentifiers().workflowID(name: name, createdAtMs: createdAtMs),
            name: name,
            createdAtMs: createdAtMs,
            updatedAtMs: createdAtMs,
            blocks: [block]
        )
        return await persist(workflow) ? workflow.id : nil
    }

    /// Changes a workflow's draft.
    public func edit(_ id: String, _ change: (inout Workflow) -> Void) {
        guard var workflow = workflow(id) else { return }
        change(&workflow)
        drafts[id] = workflow
    }

    /// Saves a workflow's draft.
    @discardableResult
    public func save(_ id: String) async -> Bool {
        guard var draft = drafts[id] else { return true }
        draft.updatedAtMs = now().timeIntervalSince1970 * 1_000
        guard await persist(draft) else { return false }
        drafts[id] = nil
        return true
    }

    /// Drops a workflow's unsaved edits.
    public func discardChanges(_ id: String) {
        drafts[id] = nil
    }

    /// Saves a copy named `name` under a new id, without its triggers; returns its id.
    public func duplicate(_ id: String, named name: String) async -> String? {
        guard var copy = workflow(id) else { return nil }
        let createdAtMs = now().timeIntervalSince1970 * 1_000
        copy.name = name
        copy.id = WorkflowIdentifiers().workflowID(name: copy.name, createdAtMs: createdAtMs)
        copy.createdAtMs = createdAtMs
        copy.updatedAtMs = createdAtMs
        copy.triggers = []
        return await persist(copy) ? copy.id : nil
    }

    /// Deletes a workflow; its past runs stay.
    public func delete(_ id: String) async {
        do {
            try await store.delete(id: id)
            workflows.removeAll { $0.id == id }
            drafts[id] = nil
            await scheduler?.reconcile(workflows)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Runs

    /// The folder a workflow last ran in, nil before its first run.
    public func folder(for id: String) -> String? {
        (defaults.dictionary(forKey: Self.foldersKey) as? [String: String])?[id]
    }

    /// Runs of a workflow, newest first.
    public func runs(of id: String) -> [WorkflowRunState] {
        runs.filter { $0.workflowID == id }
    }

    /// Runs waiting on a person: an approval, an input table or a stuck session.
    public var runsNeedingAttention: Int {
        activeRun?.needsAttention == true ? 1 : 0
    }

    /// Saves the draft, then starts a run in `folder`, remembered for the next run.
    /// - Returns: The new run's id, nil when it could not start.
    @discardableResult
    public func run(_ id: String, in folder: String) async -> String? {
        guard await save(id), let workflow = workflows.first(where: { $0.id == id }) else { return nil }
        var folders = defaults.dictionary(forKey: Self.foldersKey) as? [String: String] ?? [:]
        folders[id] = folder
        defaults.set(folders, forKey: Self.foldersKey)
        return await startRun(workflow, in: folder)
    }

    /// Stops the active run.
    public func stopRun(_ runID: String) async {
        await engine.stop(runID: runID)
    }

    /// Approves the approval step a run waits on.
    public func approve(_ runID: String, blockID: String) async {
        await perform { self.apply(try await self.engine.approve(runID: runID, blockID: blockID)) }
    }

    /// Answers the input table a run waits on, one dictionary of column values per row.
    public func submitInput(_ runID: String, blockID: String, rows: [[String: String]]) async {
        await perform { self.apply(try await self.engine.submitInput(runID: runID, blockID: blockID, rows: rows)) }
    }

    /// Runs a finished or stopped run again from its failed or interrupted steps.
    public func rerun(_ runID: String) async {
        await perform { self.apply(try await self.engine.rerun(runID: runID)) }
    }

    /// Continues an interrupted run where it stopped.
    public func resume(_ runID: String) async {
        await perform { self.apply(try await self.engine.resumeInterrupted(runID: runID)) }
    }

    /// Brings a run's session forward so the person can answer it.
    public func reveal(_ runID: String, blockID: String, slot: WorkflowSessionSlot) async {
        _ = await engine.reveal(runID: runID, blockID: blockID, sub: slot)
    }

    /// Deletes a finished run.
    public func deleteRun(_ runID: String) async {
        guard activeRun?.runID != runID else { return }
        do {
            try await runStore.delete(id: runID)
            runs.removeAll { $0.runID == runID }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Private

    private func reload() async {
        workflows = await store.all().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        runs = Array(await runStore.all(activeRunID: activeRun?.runID).prefix(Self.maxRuns))
        await scheduler?.reconcile(workflows)
    }

    /// A schedule fired: the saved workflow runs in its remembered folder, unless a run is active
    /// or it never ran (no folder yet). Unsaved edits are left alone.
    private func runScheduled(_ id: String) async {
        guard activeRun == nil, let folder = folder(for: id), let workflow = workflows.first(where: { $0.id == id }) else { return }
        await startRun(workflow, in: folder)
    }

    @discardableResult
    private func startRun(_ workflow: Workflow, in folder: String) async -> String? {
        var runID: String?
        await perform {
            let state = try await self.engine.start(workflow, workingDirectory: folder, variables: [:])
            runID = state.runID
            self.apply(state)
        }
        return runID
    }

    private func persist(_ workflow: Workflow) async -> Bool {
        do {
            try await store.save(workflow)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        workflows.removeAll { $0.id == workflow.id }
        workflows.append(workflow)
        workflows.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        await scheduler?.reconcile(workflows)
        lastError = nil
        return true
    }

    private func perform(_ action: () async throws -> Void) async {
        do {
            try await action()
            lastError = nil
        } catch {
            lastError = Self.message(for: error)
        }
    }

    /// What a failed action tells the person: the engine's own explanation when it refused.
    private static func message(for error: any Error) -> String {
        (error as? WorkflowEngineError)?.message ?? error.localizedDescription
    }

    /// Takes a state from the engine: the active run while it advances, then the list's copy.
    private func apply(_ state: WorkflowRunState) {
        activeRun = state.status == .running || state.status == .pausedNeedsInput ? state : nil
        if let index = runs.firstIndex(where: { $0.runID == state.runID }) {
            runs[index] = state
        } else {
            runs.insert(state, at: 0)
            if runs.count > Self.maxRuns { runs.removeLast(runs.count - Self.maxRuns) }
        }
    }
}
