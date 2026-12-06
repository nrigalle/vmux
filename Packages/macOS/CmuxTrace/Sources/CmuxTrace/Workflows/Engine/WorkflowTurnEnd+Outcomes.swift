extension WorkflowTurnEnd {
    /// Why a turn that ended this way fails its step; nil when the turn ended normally, waits on a
    /// person, or was stopped.
    var crashReason: String? {
        switch self {
        case .processExited: return "The Claude process exited before finishing its turn."
        case .terminalClosed: return "Terminal was closed before Claude finished responding."
        case .stopped, .needsInput, .aborted: return nil
        }
    }

    /// The verdict a pool item gets without a judge when its turn ended this way; nil for a finished
    /// turn, which is judged, and for a stop.
    var unjudgedPoolVerdict: SessionVerdict? {
        switch self {
        case .processExited: return SessionVerdict(kind: .failed, detail: "The Claude process exited before finishing this item.")
        case .terminalClosed: return SessionVerdict(kind: .failed, detail: "Terminal was closed before Claude finished responding.")
        case .needsInput: return SessionVerdict(kind: .needsInput, detail: "Hit a permission prompt; pool workers run unattended.")
        case .stopped, .aborted: return nil
        }
    }
}
