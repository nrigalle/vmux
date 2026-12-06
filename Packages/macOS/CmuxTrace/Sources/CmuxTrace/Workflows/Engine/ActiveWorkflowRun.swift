/// The run the engine drives and what it holds while the run is active.
struct ActiveWorkflowRun {
    /// Which drive of the engine this is; a rerun keeps its run id, so late callbacks compare this.
    let drive: Int
    /// Folder every session and step of the run works in.
    let workingDirectory: String
    /// The run state; every change bumps ``version``.
    private(set) var state: WorkflowRunState
    /// Changes applied so far.
    private(set) var version = 0
    /// Version of the state last sent to subscribers, so a slow save never republishes an older state.
    var publishedVersion = -1
    /// The state last sent to subscribers, the first thing a new subscriber receives.
    var published: WorkflowRunState?
    /// Sessions owned by the step at their key; each is disposed as soon as its step no longer needs it.
    var sessions: [WorkflowSessionKey: any WorkflowSession] = [:]
    /// Open agent sessions; one stays open after its step while a later step can continue it.
    var agents: [WorkflowAgentInstance: LiveAgentSession] = [:]
    /// The agent conversation each running step's turn is in, by the step's key.
    var agentSteps: [WorkflowSessionKey: WorkflowAgentInstance] = [:]
    /// The task dispatching the run's blocks.
    var task: Task<Void, Never>?
    /// Set once dispatching returned; the run only ends its sessions before the engine is idle.
    var isFinishing = false
    /// The pool block being drained, if any.
    var pool: PoolProgress?

    /// Creates the active state of a run about to be dispatched.
    init(drive: Int, workingDirectory: String, state: WorkflowRunState) {
        self.drive = drive
        self.workingDirectory = workingDirectory
        self.state = state
    }

    /// The run's id.
    var runID: String { state.runID }

    /// Applies one reducer to the state.
    mutating func update(_ change: (inout WorkflowRunState) -> Void) {
        change(&state)
        version += 1
    }
}
