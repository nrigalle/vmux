import CmuxFoundation
import SwiftUI

/// A popup button in the design's style that opens a native menu of single-choice options.
struct TracePopupMenu<Value: Hashable>: View {
    /// One menu item; the button shows `shortTitle` so three menus fit one sidebar row.
    struct Option: Identifiable {
        let value: Value
        let title: String
        var shortTitle: String?
        var id: Value { value }
    }

    let options: [Option]
    @Binding var selection: Value
    let accessibilityTitle: String
    /// Whether the button takes the row's remaining width instead of fitting its label.
    var fillsWidth = false

    @State private var isHovering = false

    var body: some View {
        Menu {
            Picker(accessibilityTitle, selection: $selection) {
                ForEach(options) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }.map { $0.shortTitle ?? $0.title } ?? "")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .cmuxFont(size: 9, weight: .semibold)
                    .foregroundStyle(Color.traceTertiary)
            }
            .cmuxFont(size: 12, weight: .medium)
            .foregroundStyle(Color.traceText)
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .frame(height: TraceMetrics.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isHovering ? Color.traceHover : Color.traceControl)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        .fixedSize(horizontal: !fillsWidth, vertical: true)
        .layoutPriority(fillsWidth ? 0 : 1)
        .onHover { isHovering = $0 }
        .accessibilityLabel(accessibilityTitle)
    }
}
