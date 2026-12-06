import CmuxFoundation
import SwiftUI

/// Says a step was deleted and offers Undo for a few seconds.
struct WorkflowUndoBanner: View {
    /// How long the banner stays.
    static let displayDuration: Duration = .seconds(8)

    let name: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(String.localizedStringWithFormat(
                String(localized: "trace.workflow.deletedStep", defaultValue: "Deleted “%@”", bundle: .module),
                name
            ))
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceText)
            .lineLimit(1)
            Button(String(localized: "trace.workflow.undo", defaultValue: "Undo", bundle: .module), action: undo)
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                .keyboardShortcut("z", modifiers: .command)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(Capsule().fill(Color.traceSurface))
        .overlay(Capsule().strokeBorder(Color.traceSeparator))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }
}
