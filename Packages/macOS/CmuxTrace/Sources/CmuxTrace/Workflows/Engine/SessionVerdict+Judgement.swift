extension SessionVerdict {
    /// The verdict a judge's decision gives a pool item: success (or loop done), failure, or needs-input.
    init(judging decision: OrchestratorDecision) {
        switch decision {
        case let .success(summary), let .loopDone(summary):
            self.init(kind: .success, detail: summary)
        case let .failed(reason):
            self.init(kind: .failed, detail: reason)
        case let .needsInput(reason):
            self.init(kind: .needsInput, detail: reason)
        }
    }
}
