internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// One file's recorded edits, oldest first, each a disclosure of its hunks.
///
/// The edits are read when the file is chosen and dropped when another is; only expanded edits
/// build their lines. The first edit starts expanded, and choices are kept per file.
struct SessionFileHistoryView: View {
    let file: SessionFileEdits
    /// Expanded edit numbers of this file, nil until the person changes them.
    @Binding var expanded: Set<Int>?
    let loadHistory: (String) async throws -> SessionFileHistory?

    @State private var state: LoadState = .loading

    /// Where the reading of the file's edits is.
    private enum LoadState {
        case loading
        case loaded(SessionFileHistory)
        case missing
        case failed
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .missing, .failed:
                Text(String(localized: "trace.dashboard.editsUnavailable", defaultValue: "The edits of this file could not be read.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .loaded(history):
                edits(history)
            }
        }
        .task(id: file) {
            do {
                state = try await loadHistory(file.path).map(LoadState.loaded) ?? .missing
            } catch is CancellationError {
                return
            } catch {
                state = .failed
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text((file.path as NSString).lastPathComponent)
                    .cmuxFont(size: 13, weight: .semibold)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.dashboard.recordedEdits", defaultValue: "%lld recorded edits", bundle: .module),
                    Int64(file.edits)
                ))
                .cmuxFont(size: 11)
                .foregroundStyle(Color.traceSecondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: "+\(file.linesAdded)")
                .cmuxFont(size: 12, monospacedDigit: true)
                .foregroundStyle(Color.traceSuccess)
            Text(verbatim: "-\(file.linesRemoved)")
                .cmuxFont(size: 12, monospacedDigit: true)
                .foregroundStyle(Color.traceError)
            TraceIconButton(
                systemImage: "folder",
                help: String(localized: "trace.dashboard.showInFinder", defaultValue: "Show in Finder", bundle: .module)
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .help(file.path)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator).frame(height: 1) }
    }

    private func edits(_ history: SessionFileHistory) -> some View {
        let open = expanded ?? Set(history.edits.first.map { [$0.number] } ?? [])
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if history.droppedEdits > 0 {
                    Text(String.localizedStringWithFormat(
                        String(localized: "trace.dashboard.droppedEdits", defaultValue: "%lld earlier edits not shown", bundle: .module),
                        Int64(history.droppedEdits)
                    ))
                    .cmuxFont(size: 11)
                    .foregroundStyle(Color.traceTertiary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                }
                ForEach(history.edits) { edit in
                    SessionFileEditView(edit: edit, isExpanded: open.contains(edit.number)) {
                        var next = open
                        if next.contains(edit.number) { next.remove(edit.number) } else { next.insert(edit.number) }
                        expanded = next
                    }
                }
            }
        }
    }
}
