import CmuxFoundation
import SwiftUI

/// The history search field: a magnifier, a plain text field, and a clear button once text is typed.
struct TraceSearchField: View {
    @Binding var text: String
    let prompt: String
    let clearHelp: String

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .cmuxFont(size: 11, weight: .medium)
                .foregroundStyle(Color.traceTertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceText)
                .focused($isFocused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceTertiary)
                }
                .buttonStyle(.plain)
                .help(clearHelp)
                .accessibilityLabel(clearHelp)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: TraceMetrics.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                .fill(Color.traceField)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                .strokeBorder(isFocused ? Color.traceAccent.opacity(0.7) : Color.traceSeparator, lineWidth: 1)
        )
    }
}
