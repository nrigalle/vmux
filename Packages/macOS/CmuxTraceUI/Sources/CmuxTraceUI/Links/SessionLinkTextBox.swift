import CmuxFoundation
import SwiftUI

/// A multi-line field of the link window: a native text editor (held keys repeat, Return adds a
/// line) on the field color, with a grey prompt while empty and an accent ring while focused.
struct SessionLinkTextBox: View {
    @Binding var text: String
    let prompt: String
    let isFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(prompt)
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .cmuxFont(size: 13)
                .foregroundStyle(Color.traceText)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 3)
                .padding(.vertical, 6)
        }
        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceField))
        .overlay(SessionLinkFieldBorder(isFocused: isFocused, isInvalid: false))
    }
}

/// The border of a link window field: separator color, a 2 pt accent ring when focused, the
/// error color when its content cannot be used.
struct SessionLinkFieldBorder: View {
    let isFocused: Bool
    let isInvalid: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
            .strokeBorder(
                isInvalid ? Color.traceError : (isFocused ? Color.traceAccent : Color.traceSeparator),
                lineWidth: isFocused || isInvalid ? 2 : 1
            )
    }
}
