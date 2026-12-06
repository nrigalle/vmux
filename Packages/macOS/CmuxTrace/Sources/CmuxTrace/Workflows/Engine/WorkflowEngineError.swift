/// Why the engine refused a request; ``message`` is the sentence shown to the person.
public enum WorkflowEngineError: Error, Sendable, Hashable {
    /// Another run is active; the engine drives one run at a time.
    case runAlreadyActive(runID: String)
    /// The workflow cannot run; every problem, in the validator's order.
    case invalidWorkflow([WorkflowValidationError])
    /// No saved run has this id.
    case runNotFound(runID: String)
    /// The run is not paused on this approval step.
    case notAwaitingApproval(blockID: String)
    /// The run is not paused on this input step.
    case notAwaitingInput(blockID: String)
    /// The submitted table was refused, with the reason for the person.
    case inputRejected(String)
    /// Only a failed run is run again from scratch.
    case runNotFailed(runID: String)
    /// Only an interrupted run is resumed.
    case runNotInterrupted(runID: String)
    /// The run has no pinned working folder (a schema version 1 run), so it cannot continue.
    case missingWorkingDirectory(runID: String)

    /// The sentence shown to the person.
    public var message: String {
        switch self {
        case .runAlreadyActive:
            return "A workflow is already running. Wait for it to finish or stop it first."
        case let .invalidWorkflow(errors):
            return errors.map(\.message).joined(separator: " ")
        case .runNotFound:
            return "Run not found."
        case .notAwaitingApproval:
            return "This run is not waiting on an approval step."
        case .notAwaitingInput:
            return "This run is not waiting on this input step."
        case let .inputRejected(reason):
            return reason
        case .runNotFailed:
            return "Only a failed run can be run again."
        case .runNotInterrupted:
            return "Only an interrupted run can be resumed."
        case .missingWorkingDirectory:
            return "This run has no working folder to continue in."
        }
    }
}
