import CmuxTrace
import SwiftUI

/// What a step, a run or an agent is doing, as the rail and the sidebar mark it: one glyph and
/// one color per state, always next to words, so color never carries the meaning alone.
enum WorkflowGlyphState: Equatable, Sendable {
    case pending
    case queued
    case running
    case judging
    case needsYou
    case done
    case failed
    case skipped
    /// A run stopped before it finished.
    case stopped
    /// An agent whose session is closed until a later step needs it.
    case dormant
    /// An agent whose session is being reopened.
    case resuming

    /// The state of a block, worker or merger.
    init(_ status: BlockStatus) {
        switch status {
        case .pending: self = .pending
        case .running: self = .running
        case .judging: self = .judging
        case .done: self = .done
        case .skipped: self = .skipped
        case .stuck: self = .needsYou
        case .failed: self = .failed
        case .interrupted: self = .stopped
        }
    }

    /// The state of a whole run: needing a person wins over working, as the sidebar must say it.
    init(_ run: WorkflowRunState) {
        if run.needsAttention {
            self = .needsYou
            return
        }
        switch run.status {
        case .running: self = .running
        case .pausedNeedsInput: self = .needsYou
        case .completed: self = .done
        case .failed: self = .failed
        case .interrupted: self = .stopped
        }
    }

    /// Glyph color.
    var tint: Color {
        switch self {
        case .pending, .queued, .skipped, .stopped, .dormant: return .traceSecondary
        case .running, .resuming: return .traceRunning
        case .judging: return .traceJudging
        case .needsYou: return .traceAttention
        case .done: return .traceSuccess
        case .failed: return .traceError
        }
    }

    /// The state in words.
    var word: String {
        switch self {
        case .pending: return String(localized: "trace.workflow.state.waiting", defaultValue: "Waiting", bundle: .module)
        case .queued: return String(localized: "trace.workflow.state.queued", defaultValue: "Queued", bundle: .module)
        case .running: return String(localized: "trace.workflow.state.running", defaultValue: "Running", bundle: .module)
        case .judging: return String(localized: "trace.workflow.state.judging", defaultValue: "Judging", bundle: .module)
        case .needsYou: return String(localized: "trace.workflow.state.needsYou", defaultValue: "Needs you", bundle: .module)
        case .done: return String(localized: "trace.workflow.state.done", defaultValue: "Done", bundle: .module)
        case .failed: return String(localized: "trace.workflow.state.failed", defaultValue: "Failed", bundle: .module)
        case .skipped: return String(localized: "trace.workflow.state.skipped", defaultValue: "Skipped", bundle: .module)
        case .stopped: return String(localized: "trace.workflow.state.stopped", defaultValue: "Stopped", bundle: .module)
        case .dormant: return String(localized: "trace.workflow.state.dormant", defaultValue: "Dormant", bundle: .module)
        case .resuming: return String(localized: "trace.workflow.state.resuming", defaultValue: "Resuming", bundle: .module)
        }
    }
}
