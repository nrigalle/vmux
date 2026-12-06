import CmuxTrace

/// An input table a run waits on, for the sheet that fills it.
struct WorkflowPendingInput: Identifiable {
    let runID: String
    let block: InputBlock

    var id: String { "\(runID)/\(block.id)" }
}
