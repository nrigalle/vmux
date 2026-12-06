import CmuxTrace
import SwiftUI

/// How a canvas node looks: neutral while editing; in a run, color means state only.
enum WorkflowNodeState: Equatable {
    /// Definition mode.
    case idle
    case pending
    case running
    case judging
    case done
    case needsYou
    case failed
    case skipped
    case interrupted

    /// The node state of a block, worker or merger status.
    init(_ status: BlockStatus) {
        switch status {
        case .pending: self = .pending
        case .running: self = .running
        case .judging: self = .judging
        case .done: self = .done
        case .skipped: self = .skipped
        case .stuck: self = .needsYou
        case .failed: self = .failed
        case .interrupted: self = .interrupted
        }
    }

    /// Border and label color, nil for the neutral look.
    var tint: Color? {
        switch self {
        case .idle, .pending, .skipped: return nil
        case .running: return .traceRunning
        case .judging: return .traceJudging
        case .done: return .traceSuccess
        case .needsYou: return .traceAttention
        case .failed: return .traceError
        case .interrupted: return .traceMuted
        }
    }

    /// Small mark on the node's corner, nil for none.
    var badge: String? {
        switch self {
        case .done: return "checkmark"
        case .needsYou: return "exclamationmark"
        case .failed: return "xmark"
        default: return nil
        }
    }

    /// The state word under a node in a run.
    var word: String? {
        switch self {
        case .idle: return nil
        case .pending: return String(localized: "trace.workflow.state.waiting", defaultValue: "Waiting", bundle: .module)
        case .running: return String(localized: "trace.workflow.state.running", defaultValue: "Running", bundle: .module)
        case .judging: return String(localized: "trace.workflow.state.judging", defaultValue: "Judging", bundle: .module)
        case .done: return String(localized: "trace.workflow.state.done", defaultValue: "Done", bundle: .module)
        case .needsYou: return String(localized: "trace.workflow.state.needsYou", defaultValue: "Needs you", bundle: .module)
        case .failed: return String(localized: "trace.workflow.state.failed", defaultValue: "Failed", bundle: .module)
        case .skipped: return String(localized: "trace.workflow.state.skipped", defaultValue: "Skipped", bundle: .module)
        case .interrupted: return String(localized: "trace.workflow.state.interrupted", defaultValue: "Interrupted", bundle: .module)
        }
    }
}
