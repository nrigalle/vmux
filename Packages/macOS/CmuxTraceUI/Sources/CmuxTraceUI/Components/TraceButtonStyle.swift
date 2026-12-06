import CmuxFoundation
import SwiftUI

/// The design's 28 pt buttons: blue primary, neutral secondary.
struct TraceButtonStyle: ButtonStyle {
    /// Visual weight of the button.
    enum Kind {
        case primary, secondary
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        TraceButtonBody(kind: kind, configuration: configuration)
    }
}

/// Renders a ``TraceButtonStyle`` button, tracking hover.
private struct TraceButtonBody: View {
    let kind: TraceButtonStyle.Kind
    let configuration: ButtonStyle.Configuration

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .cmuxFont(size: 13, weight: .medium)
            .lineLimit(1)
            .foregroundStyle(kind == .primary ? Color.white : Color.traceText)
            .padding(.horizontal, 12)
            .frame(height: TraceMetrics.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(fill)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }

    private var fill: Color {
        switch kind {
        case .primary: return isHovering ? .tracePrimaryHover : .tracePrimaryFill
        case .secondary: return isHovering ? .traceHover : .traceControl
        }
    }
}
