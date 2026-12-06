import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A hunk's lines in 12 pt monospaced text on 18 pt rows, with old and new line numbers in two
/// 44 pt gutters when the transcript recorded them. A long line wraps, as `git diff` does in a
/// terminal, so nothing is hidden and the gutters stay in place.
struct SessionDiffHunkView: View {
    /// Width of each line-number gutter.
    private static let gutterWidth: CGFloat = 44
    /// Height of a line.
    private static let lineHeight: CGFloat = 18

    let hunk: SessionDiffHunk

    var body: some View {
        let hasNumbers = hunk.lines.contains { $0.oldNumber != nil || $0.newNumber != nil }
        VStack(alignment: .leading, spacing: 4) {
            if hunk.isTooLarge {
                note(String(localized: "trace.dashboard.hunkTooLarge", defaultValue: "This edit is too large to show.", bundle: .module))
            } else {
                if hunk.isWrittenContent {
                    note(String(localized: "trace.dashboard.writtenContent", defaultValue: "Written content", bundle: .module))
                } else if !hasNumbers {
                    note(String(localized: "trace.dashboard.noLineNumbers", defaultValue: "Line numbers unavailable", bundle: .module))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                        row(line, showsGutters: hasNumbers)
                    }
                }
                .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceCanvas))
                .clipShape(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous))
                .textSelection(.enabled)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 11)
            .foregroundStyle(Color.traceTertiary)
    }

    private func row(_ line: SessionDiffLine, showsGutters: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if showsGutters {
                number(line.oldNumber)
                number(line.newNumber)
            }
            Text(marker(line.kind))
                .frame(width: 16, alignment: .center)
                .foregroundStyle(tint(line.kind))
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(Color.traceText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cmuxFont(size: 12, design: .monospaced)
        .frame(minHeight: Self.lineHeight)
        .background(background(line.kind))
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .cmuxFont(size: 11, design: .monospaced)
            .foregroundStyle(Color.traceTertiary)
            .frame(width: Self.gutterWidth, alignment: .trailing)
            .padding(.trailing, 6)
    }

    private func marker(_ kind: SessionDiffLine.Kind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "-"
        case .context: return " "
        }
    }

    private func tint(_ kind: SessionDiffLine.Kind) -> Color {
        switch kind {
        case .added: return .traceSuccess
        case .removed: return .traceError
        case .context: return .traceTertiary
        }
    }

    private func background(_ kind: SessionDiffLine.Kind) -> Color {
        switch kind {
        case .added: return Color.traceSuccess.opacity(0.12)
        case .removed: return Color.traceError.opacity(0.12)
        case .context: return .clear
        }
    }
}
