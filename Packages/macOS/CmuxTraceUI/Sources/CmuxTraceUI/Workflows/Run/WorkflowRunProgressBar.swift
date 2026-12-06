import CmuxFoundation
import SwiftUI

/// The 36 pt line above a run's terminals: where the run is, and what it has cost so far.
struct WorkflowRunProgressBar: View {
    let line: String
    let state: WorkflowGlyphState
    /// API-equivalent cost so far, empty when unknown.
    let cost: String

    var body: some View {
        HStack(spacing: 8) {
            WorkflowStateGlyph(state: state, size: 12)
            Text(line)
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if !cost.isEmpty {
                Text(cost)
                    .cmuxFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(Color.traceSecondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.traceSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
