import CmuxFoundation
import SwiftUI

/// The canvas zoom, bottom right, 32 pt high: out, the scale (actual size on click), in, and fit.
/// Command minus and plus zoom by a fifth, Command 0 shows actual size, Shift Command 0 fits.
struct WorkflowZoomControls: View {
    let scale: CGFloat
    let zoom: (CGFloat) -> Void
    let fit: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            TraceIconButton(systemImage: "minus", help: String(localized: "trace.workflow.zoomOut", defaultValue: "Zoom out", bundle: .module)) {
                zoom(scale / WorkflowCanvasCamera.zoomStep)
            }
            .keyboardShortcut("-", modifiers: .command)
            Button {
                zoom(1)
            } label: {
                Text(scale, format: .percent.precision(.fractionLength(0)))
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(width: 52, height: TraceMetrics.rowButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("0", modifiers: .command)
            .help(String(localized: "trace.workflow.zoomReset", defaultValue: "Actual size", bundle: .module))
            TraceIconButton(systemImage: "plus", help: String(localized: "trace.workflow.zoomIn", defaultValue: "Zoom in", bundle: .module)) {
                zoom(scale * WorkflowCanvasCamera.zoomStep)
            }
            .keyboardShortcut("=", modifiers: .command)
            Rectangle().fill(Color.traceSeparator).frame(width: 1, height: 16).padding(.horizontal, 2)
            TraceIconButton(systemImage: "arrow.up.left.and.arrow.down.right", help: String(localized: "trace.workflow.zoomFit", defaultValue: "Fit the workflow", bundle: .module), action: fit)
                .keyboardShortcut("0", modifiers: [.command, .shift])
        }
        .padding(4)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.traceSurface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.traceSeparator))
    }
}
