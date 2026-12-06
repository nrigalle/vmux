import CmuxFoundation
import CmuxTrace
import SwiftUI

/// One recorded edit: a 52 pt header (number, time, who and which tool) that discloses its hunks.
///
/// A recorded edit is evidence, not a net diff: a failed call says so, written content is labeled
/// as such, and hunks without known positions say so rather than inventing line numbers.
struct SessionFileEditView: View {
    let edit: SessionFileEdit
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) { header }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded
                    ? String(localized: "trace.dashboard.expanded", defaultValue: "Expanded", bundle: .module)
                    : String(localized: "trace.dashboard.collapsed", defaultValue: "Collapsed", bundle: .module))
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(edit.hunks.enumerated()), id: \.offset) { _, hunk in
                        SessionDiffHunkView(hunk: hunk)
                    }
                }
                .padding(.leading, 30)
                .padding(.trailing, 12)
                .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator.opacity(0.6)).frame(height: 1) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "chevron.right")
                .cmuxFont(size: 12, weight: .semibold)
                .foregroundStyle(Color.traceTertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .cmuxFont(size: 13, weight: .medium)
                        .foregroundStyle(Color.traceText)
                    if edit.failed {
                        Text(String(localized: "trace.dashboard.failedEdit", defaultValue: "Failed edit attempt", bundle: .module))
                            .cmuxFont(size: 11, weight: .medium)
                            .foregroundStyle(Color.traceError)
                    }
                }
                Text(subtitle)
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .contentShape(Rectangle())
    }

    /// `Edit 2 · 10:13:41`.
    private var title: String {
        let number = String.localizedStringWithFormat(String(localized: "trace.dashboard.editNumber", defaultValue: "Edit %lld", bundle: .module), Int64(edit.number))
        guard let date = edit.date else { return number }
        return "\(number) · \(date.formatted(.dateTime.hour().minute().second()))"
    }

    /// Who made it and with which tool; collapsed, also its hunk count and recorded lines.
    private var subtitle: String {
        var parts = [edit.provenance, edit.tool].compactMap { $0 }
        if !isExpanded {
            parts.append(String.localizedStringWithFormat(
                String(localized: "trace.dashboard.hunkCount", defaultValue: "%lld hunks", bundle: .module),
                Int64(edit.hunks.count)
            ))
            if edit.linesAdded + edit.linesRemoved > 0 {
                parts.append("+\(edit.linesAdded) -\(edit.linesRemoved)")
            }
        }
        return parts.joined(separator: " · ")
    }
}
