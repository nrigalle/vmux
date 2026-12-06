/// Everything about one run of a workflow: a frozen copy of the workflow, the state of each block,
/// and the run variables. Stored as schema version 2 run files.
///
/// Transitions are value mutations (`apply…` methods), each the port of one Claude Trace reducer, so
/// the engine only sequences them and every rule can be tested without sessions.
public struct WorkflowRunState: Sendable, Hashable {
    /// Schema version written to run files; version 1 files are still read.
    public static let schemaVersion = 2
    /// Longest script log kept, in UTF-16 units; older text is dropped first.
    public static let logTailLimit = 16_384

    /// Run id, see ``WorkflowIdentifiers/runID(startedAtMs:randomFraction:)``.
    public var runID: String
    /// Id of the workflow the run started from.
    public var workflowID: String
    /// Name given by the user, empty by default.
    public var name: String
    /// Working folder pinned at creation; nil only for runs from schema version 1 files.
    public var cwd: String?
    /// The workflow as it was when the run started; later edits never reach the run.
    public var workflowSnapshot: Workflow
    /// Start time, epoch milliseconds.
    public var startedAtMs: Double
    /// End time, epoch milliseconds; nil while not finished.
    public var endedAtMs: Double?
    /// Where the run stands.
    public var status: RunStatus
    /// Block states in workflow order.
    public var blocks: [BlockRun]
    /// Run variables.
    public var variables: [String: String]
    /// The latest session of each agent conversation, which the next step using it continues.
    public var agentSessions: [WorkflowAgentInstance: AgentSessionRecord]

    /// Creates a run state from explicit values.
    public init(
        runID: String,
        workflowID: String,
        name: String,
        cwd: String?,
        workflowSnapshot: Workflow,
        startedAtMs: Double,
        endedAtMs: Double?,
        status: RunStatus,
        blocks: [BlockRun],
        variables: [String: String],
        agentSessions: [WorkflowAgentInstance: AgentSessionRecord] = [:]
    ) {
        self.runID = runID
        self.workflowID = workflowID
        self.name = name
        self.cwd = cwd
        self.workflowSnapshot = workflowSnapshot
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
        self.status = status
        self.blocks = blocks
        self.variables = variables
        self.agentSessions = agentSessions
    }

    /// A fresh run: every block pending, no variables, no agent session.
    /// - Parameters:
    ///   - workflow: The workflow, frozen into the run.
    ///   - runID: Run id.
    ///   - startedAtMs: Start time.
    ///   - cwd: Working folder.
    public init(starting workflow: Workflow, runID: String, startedAtMs: Double, cwd: String?) {
        self.init(
            runID: runID,
            workflowID: workflow.id,
            name: "",
            cwd: cwd,
            workflowSnapshot: workflow,
            startedAtMs: startedAtMs,
            endedAtMs: nil,
            status: .running,
            blocks: workflow.blocks.map(Self.initialBlockRun),
            variables: [:]
        )
    }

    /// The first pending block in workflow order, the next one to run.
    public var nextPendingBlockID: String? {
        blocks.first { $0.status == .pending }?.blockID
    }

    /// The state of block `id`.
    public func blockRun(_ id: String) -> BlockRun? {
        blocks.first { $0.blockID == id }
    }

    /// Outputs visible to `${blocks.ID.output}`: blocks that are done or being judged.
    public var blockOutputs: [String: String] {
        var outputs: [String: String] = [:]
        for block in blocks where block.status == .done || block.status == .judging {
            if let value = block.resolvedOutput { outputs[block.blockID] = value }
        }
        return outputs
    }

    /// Whether any block, worker or merger waits on a person, even while the run itself reads `running`.
    public var needsAttention: Bool {
        status == .pausedNeedsInput || blocks.contains { block in
            block.status == .stuck
                || block.parallel?.workerRuns.contains { $0.status == .stuck } == true
                || block.parallel?.mergerStatus == .stuck
        }
    }

    /// Statuses of the run, blocks, mergers and workers joined; changes whenever the UI must redraw colors.
    public var shapeSignature: String {
        var parts = [status.rawValue]
        for block in blocks {
            parts.append(block.blockID)
            parts.append(block.status.rawValue)
            if let parallel = block.parallel {
                parts.append(parallel.mergerStatus.rawValue)
                parts += parallel.workerRuns.map(\.status.rawValue)
            }
        }
        return parts.joined(separator: "|")
    }

    static func initialBlockRun(for block: WorkflowBlock) -> BlockRun {
        guard case let .parallel(parallel) = block else { return BlockRun(blockID: block.id) }
        return BlockRun(
            blockID: block.id,
            parallel: ParallelRunState(workerRuns: parallel.workers.map { ParallelWorkerRun(workerBlockID: $0.id) })
        )
    }

    /// Applies `change` to every block run with `id`.
    mutating func updateBlock(_ id: String, _ change: (inout BlockRun) -> Void) {
        for index in blocks.indices where blocks[index].blockID == id {
            change(&blocks[index])
        }
    }
}
