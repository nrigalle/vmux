import CmuxTrace
import SwiftUI

/// The transparent part of the Live view, where the run's terminals show through. It reports its
/// place to the model so the app lays the terminals out exactly there, and takes no clicks.
struct WorkflowTerminalWindow: View {
    /// Coordinate space of the Workflows page, which covers the terminals' area exactly.
    static let pageSpace = "trace.workflowPage"

    let model: TraceSidebarModel

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(Self.pageSpace))
            Color.clear
                .onAppear { report(frame) }
                .onChange(of: frame) { _, newFrame in report(newFrame) }
                .onDisappear { model.runTerminalInsets = nil }
        }
        .allowsHitTesting(false)
    }

    private func report(_ frame: CGRect) {
        let insets = TraceInsets(top: frame.minY, leading: frame.minX)
        if model.runTerminalInsets != insets { model.runTerminalInsets = insets }
    }
}
