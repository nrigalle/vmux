import CmuxFoundation
import SwiftUI

/// A square icon button with a filled background, used for row actions shown on hover.
struct TraceIconButton: View {
    let systemImage: String
    let help: String
    var size: CGFloat = TraceMetrics.rowButtonSize
    var isOn = false
    /// Icon color overriding the normal and hover colors, for confirmations.
    var tint: Color?
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        // A disabled button does not answer the pointer.
        let isLit = isHovering && isEnabled
        Button(action: action) {
            Image(systemName: systemImage)
                .cmuxFont(size: 11, weight: .medium)
                .foregroundStyle(tint ?? (isOn ? Color.traceAccentText : (isLit ? Color.traceText : Color.traceSecondary)))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                        .fill(isOn ? Color.traceSelection : (isLit ? Color.traceHover : Color.traceControl))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
