import CmuxFoundation
import SwiftUI

/// The judge beside a checked step: after each turn it reads the conversation and decides whether
/// the task is finished.
struct WorkflowOrchestratorBadge: View {
    let state: WorkflowNodeState

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.traceSeparator)
                .frame(width: 16, height: 1)
            Circle()
                .fill(Color.traceSurface)
                .overlay(Circle().strokeBorder(state.tint ?? Color.traceSeparator))
                .overlay(
                    Image(systemName: "gearshape")
                        .cmuxFont(size: 12, weight: .medium)
                        .foregroundStyle(state.tint ?? Color.traceSecondary)
                )
                .frame(width: WorkflowCanvasMetrics.orchestratorDiameter, height: WorkflowCanvasMetrics.orchestratorDiameter)
            Text(label)
                .cmuxFont(size: 12)
                .foregroundStyle(state.tint ?? Color.traceSecondary)
                .padding(.leading, 8)
        }
        .fixedSize()
        .help(String(localized: "trace.workflow.judgeHelp", defaultValue: "Checks whether this task is finished after each turn.", bundle: .module))
    }

    private var label: String {
        switch state {
        case .done: return String(localized: "trace.workflow.orchestratorPassed", defaultValue: "Passed", bundle: .module)
        case .judging: return String(localized: "trace.workflow.state.judging", defaultValue: "Judging", bundle: .module)
        case .needsYou: return String(localized: "trace.workflow.state.needsYou", defaultValue: "Needs you", bundle: .module)
        case .failed: return String(localized: "trace.workflow.orchestratorFailed", defaultValue: "Not done", bundle: .module)
        default: return String(localized: "trace.workflow.judge", defaultValue: "Judge", bundle: .module)
        }
    }
}
