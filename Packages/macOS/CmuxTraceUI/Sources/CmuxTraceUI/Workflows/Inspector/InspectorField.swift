import CmuxFoundation
import SwiftUI

/// A labelled row of a block inspector: the label above its control, an optional hint below.
struct InspectorField<Control: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .cmuxFont(size: 11, weight: .medium)
                .foregroundStyle(Color.traceSecondary)
            control
            if let hint {
                Text(hint)
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A multi-line text box of an inspector, monospaced for code.
struct InspectorTextBox: View {
    @Binding var text: String
    var height: CGFloat = 96
    var isCode = false

    var body: some View {
        TextEditor(text: $text)
            .cmuxFont(size: 12, design: isCode ? .monospaced : .default)
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.traceField))
            .overlay(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).strokeBorder(Color.traceSeparator))
    }
}
