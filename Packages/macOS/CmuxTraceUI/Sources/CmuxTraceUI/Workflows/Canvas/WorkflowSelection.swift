import CmuxTrace

/// What is selected on the canvas: a block, a parallel worker, or a parallel block's merger.
enum WorkflowSelection: Hashable {
    case block(String)
    case worker(parallelID: String, workerID: String)
    case merger(parallelID: String)

    /// The top-level block the selection belongs to.
    var blockID: String {
        switch self {
        case let .block(id): return id
        case let .worker(parallelID, _): return parallelID
        case let .merger(parallelID): return parallelID
        }
    }
}

extension WorkflowSelection {
    /// The node a person must answer in a run: a paused step, or a stuck worker or merger.
    init?(waitingIn run: WorkflowRunState) {
        for block in run.blocks {
            if block.status == .stuck {
                self = .block(block.blockID)
                return
            }
            if let parallel = block.parallel {
                if let worker = parallel.workerRuns.first(where: { $0.status == .stuck }) {
                    self = .worker(parallelID: block.blockID, workerID: worker.workerBlockID)
                    return
                }
                if parallel.mergerStatus == .stuck {
                    self = .merger(parallelID: block.blockID)
                    return
                }
            }
        }
        return nil
    }
}

extension WorkflowSelection {
    /// The engine's name for the session behind this node.
    var sessionSlot: WorkflowSessionSlot {
        switch self {
        case .block: return .main
        case let .worker(_, workerID): return .worker(workerID)
        case .merger: return .merger
        }
    }
}
