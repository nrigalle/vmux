import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The 56 pt row above a run: `Workflow / Today 10:12`, then Live | Graph | Activity, Stop and More.
struct WorkflowRunToolbar: View {
    /// What the toolbar's buttons do.
    struct Actions {
        let stop: () -> Void
        let resume: () -> Void
        let rerun: () -> Void
        let showDefinition: () -> Void
        let delete: () -> Void
    }

    let workflowName: String
    let run: WorkflowRunState
    @Binding var tab: WorkflowRunTab
    /// Whether the run's terminals are open, so Live can show them.
    let hasTerminals: Bool
    /// Whether the rail is hidden, so the toolbar offers to show it.
    let isRailHidden: Bool
    let showRail: () -> Void
    let actions: Actions

    @State private var isConfirmingDelete = false
    private let format = TraceFormat()

    var body: some View {
        HStack(spacing: 12) {
            if isRailHidden, tab == .live {
                TraceIconButton(
                    systemImage: "sidebar.left",
                    help: String(localized: "trace.run.showSteps", defaultValue: "Show steps", bundle: .module),
                    size: TraceMetrics.controlHeight,
                    action: showRail
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button(action: actions.showDefinition) {
                    Text(workflowName)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceSecondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(String(localized: "trace.run.openDefinition", defaultValue: "Open the workflow", bundle: .module))
                Text(verbatim: "/")
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                Text(format.runStart(Date(timeIntervalSince1970: run.startedAtMs / 1_000), now: Date()))
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: 12)
            Picker("", selection: $tab) {
                Text(String(localized: "trace.run.live", defaultValue: "Live", bundle: .module)).tag(WorkflowRunTab.live)
                Text(String(localized: "trace.run.graph", defaultValue: "Graph", bundle: .module)).tag(WorkflowRunTab.graph)
                Text(String(localized: "trace.run.activity", defaultValue: "Activity", bundle: .module)).tag(WorkflowRunTab.activity)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(!hasTerminals && tab == .live)
            primaryAction
            moreMenu
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Color.traceSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
        .confirmationDialog(
            String(localized: "trace.run.deleteTitle", defaultValue: "Delete this run?", bundle: .module),
            isPresented: $isConfirmingDelete
        ) {
            Button(String(localized: "trace.run.delete", defaultValue: "Delete run", bundle: .module), role: .destructive, action: actions.delete)
        } message: {
            Text(String(localized: "trace.run.deleteMessage", defaultValue: "Its sessions stay in History.", bundle: .module))
        }
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch run.status {
        case .running, .pausedNeedsInput:
            Button(role: .destructive, action: actions.stop) {
                Label(String(localized: "trace.workflow.stop", defaultValue: "Stop run", bundle: .module), systemImage: "stop.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(TraceButtonStyle(kind: .secondary))
        case .interrupted:
            Button(String(localized: "trace.workflow.resume", defaultValue: "Resume", bundle: .module), action: actions.resume)
                .buttonStyle(TraceButtonStyle(kind: .primary))
        case .failed:
            Button(String(localized: "trace.workflow.rerun", defaultValue: "Run failed steps again", bundle: .module), action: actions.rerun)
                .buttonStyle(TraceButtonStyle(kind: .primary))
        case .completed:
            EmptyView()
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(String(localized: "trace.run.openDefinition", defaultValue: "Open the workflow", bundle: .module), action: actions.showDefinition)
            Divider()
            Button(String(localized: "trace.run.delete", defaultValue: "Delete run", bundle: .module), role: .destructive) {
                isConfirmingDelete = true
            }
            .disabled(run.status == .running || run.status == .pausedNeedsInput)
        } label: {
            Image(systemName: "ellipsis")
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceText)
                .frame(width: TraceMetrics.controlHeight, height: TraceMetrics.controlHeight)
                .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceControl))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
    }
}
