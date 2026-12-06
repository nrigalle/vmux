import CmuxFoundation
import SwiftUI

/// The Workflows page with no workflow yet: what a workflow does, and the button that makes one.
struct WorkflowsEmptyPage: View {
    let create: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .cmuxFont(size: 40)
                .foregroundStyle(Color.traceSecondary)
                .padding(.bottom, 16)
            Text(String(localized: "trace.workflow.emptyTitle", defaultValue: "Build a workflow", bundle: .module))
                .cmuxFont(size: 20, weight: .semibold)
                .foregroundStyle(Color.traceText)
            Text(String(localized: "trace.workflow.emptyMessage2", defaultValue: "Give agents tasks, connect their work, and follow each run.", bundle: .module))
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Button(String(localized: "trace.workflow.create", defaultValue: "Create workflow", bundle: .module), action: create)
                .buttonStyle(TraceButtonStyle(kind: .primary))
                .controlSize(.large)
                .padding(.top, 20)
        }
        .frame(width: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.traceCanvas)
    }
}
