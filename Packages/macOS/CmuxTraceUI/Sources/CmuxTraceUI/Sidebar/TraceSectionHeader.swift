import CmuxFoundation
import SwiftUI

/// A section's title with its count and its trailing buttons: the anchor the eye finds first in
/// each pane.
struct TraceSectionHeader: View {
    /// One trailing button.
    struct Action {
        let systemImage: String
        let help: String
        /// Drawn selected, for a button that shows or hides something.
        var isOn = false
        /// A disabled button stays in place, dimmed, and still explains itself on hover.
        var isEnabled = true
        let perform: () -> Void
    }

    let title: String
    var count: Int?
    /// Trailing buttons, left to right, 4 pt apart.
    var actions: [Action] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .cmuxFont(size: 13, weight: .semibold)
                .foregroundStyle(Color.traceText)
            if let count {
                Text(count, format: .number)
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(Color.traceSecondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(actions, id: \.systemImage) { action in
                    TraceIconButton(systemImage: action.systemImage, help: action.help, isOn: action.isOn, action: action.perform)
                        .disabled(!action.isEnabled)
                        .opacity(action.isEnabled ? 1 : 0.4)
                }
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.leading, 18)
        .padding(.trailing, TraceMetrics.controlInset)
        .frame(height: TraceMetrics.sectionHeaderHeight)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }
}
