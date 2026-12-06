import Foundation
import Testing
@testable import CmuxTrace

/// An engine wired to scripted Claude sessions, a scripted step runner, a manual sleeper and a run
/// store in a scratch folder.
@MainActor
final class EngineHarness {
    /// Working folder every run of the harness uses.
    nonisolated static let folder = "/work"
    /// The engine's clock: every timestamp is this instant.
    nonisolated static let nowMs = 1_000_000.0

    let conditions = ConditionWaiter()
    let sessions: ScriptedSessionRunner
    let steps: ScriptedStepRunner
    let sleeper: ManualSleeper
    let store: WorkflowRunStore
    let engine: WorkflowEngine
    private let directory: TestDirectory

    init(permissionMode: ClaudePermissionMode = .bypassPermissions) throws {
        directory = try TestDirectory()
        sessions = ScriptedSessionRunner(conditions: conditions)
        steps = ScriptedStepRunner(conditions: conditions)
        let sleeper = ManualSleeper(conditions: conditions)
        self.sleeper = sleeper
        store = WorkflowRunStore(folder: directory.url.appendingPathComponent("runs", isDirectory: true))
        engine = WorkflowEngine(
            sessionRunner: sessions,
            stepRunner: steps,
            runStore: store,
            permissionMode: permissionMode,
            now: { Date(timeIntervalSince1970: Self.nowMs / 1_000) },
            sleep: { try await sleeper.sleep(for: $0) }
        )
    }

    /// Starts a workflow of `blocks` (with `agents` and a judge agent) and returns the run's first state.
    func start(
        _ blocks: [WorkflowBlock],
        variables: [String: String] = [:],
        agents: [WorkflowAgent] = [],
        judge: String? = nil
    ) async throws -> WorkflowRunState {
        var workflow = Fixtures.workflow(blocks)
        workflow.agents = agents
        workflow.judgeAgentID = judge
        return try await engine.start(workflow, workingDirectory: Self.folder, variables: variables)
    }

    /// Runs a workflow of `blocks` until the engine is idle and returns the saved final state.
    func run(
        _ blocks: [WorkflowBlock],
        variables: [String: String] = [:],
        agents: [WorkflowAgent] = [],
        judge: String? = nil
    ) async throws -> WorkflowRunState {
        let first = try await start(blocks, variables: variables, agents: agents, judge: judge)
        await engine.waitUntilIdle()
        return try await saved(first.runID)
    }

    /// The saved state of `runID`.
    func saved(_ runID: String) async throws -> WorkflowRunState {
        try #require(await store.run(id: runID))
    }

    /// Returns once `condition` holds.
    func until(_ condition: @escaping @MainActor () -> Bool) async {
        await conditions.until(condition)
    }
}
