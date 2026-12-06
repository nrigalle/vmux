internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The Files pane: the files a session edited on the left, the chosen file's recorded edits on the
/// right. The column is 240 pt wide and can be dragged between 200 and 360 pt.
struct SessionFilesView: View {
    /// Column width limits and default, in points.
    private static let columnWidths: ClosedRange<CGFloat> = 200...360
    private static let defaultColumnWidth: CGFloat = 240

    let files: [SessionFileEdits]
    let memoryFiles: [SessionFileEdits]
    let search: String
    /// Reads one file's recorded edits; nil when the transcript no longer has them.
    let loadHistory: (String) async throws -> SessionFileHistory?

    @State private var selection: String?
    @State private var columnWidth = Self.defaultColumnWidth
    @State private var dragStartWidth: CGFloat?
    @State private var expandedEdits: [String: Set<Int>] = [:]

    var body: some View {
        if files.isEmpty && memoryFiles.isEmpty {
            Text(String(localized: "trace.dashboard.noFiles", defaultValue: "No file changes.", bundle: .module))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            split
        }
    }

    private var split: some View {
        let shownFiles = filtered(files)
        let shownMemory = filtered(memoryFiles)
        return HStack(spacing: 0) {
            list(files: shownFiles, memory: shownMemory)
                .frame(width: columnWidth)
            divider
            Group {
                if let path = selection, let file = (files + memoryFiles).first(where: { $0.path == path }) {
                    SessionFileHistoryView(
                        file: file,
                        expanded: Binding(
                            get: { expandedEdits[path] },
                            set: { expandedEdits[path] = $0 }
                        ),
                        loadHistory: loadHistory
                    )
                    .id(path)
                } else {
                    Text(String(localized: "trace.dashboard.chooseFile", defaultValue: "Choose a file to see its recorded edits.", bundle: .module))
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selection == nil { selection = (files + memoryFiles).first?.path }
        }
    }

    private func list(files: [SessionFileEdits], memory: [SessionFileEdits]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(files) { file in
                    SessionFileRow(file: file, isSelected: selection == file.path) { selection = file.path }
                }
                if !memory.isEmpty {
                    Text(String(localized: "trace.dashboard.memory", defaultValue: "Memory", bundle: .module))
                        .cmuxFont(size: 11, weight: .semibold)
                        .foregroundStyle(Color.traceTertiary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                    ForEach(memory) { file in
                        SessionFileRow(file: file, isSelected: selection == file.path) { selection = file.path }
                    }
                }
                if files.isEmpty, memory.isEmpty, !search.isEmpty {
                    Text(String(localized: "trace.dashboard.noFileMatch", defaultValue: "No files match.", bundle: .module))
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceTertiary)
                        .padding(10)
                }
            }
            .padding(6)
        }
    }

    /// The column's right edge, dragged to resize it.
    private var divider: some View {
        Rectangle()
            .fill(Color.traceSeparator)
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let start = dragStartWidth ?? columnWidth
                                dragStartWidth = start
                                columnWidth = min(max(start + value.translation.width, Self.columnWidths.lowerBound), Self.columnWidths.upperBound)
                            }
                            .onEnded { _ in dragStartWidth = nil }
                    )
            }
    }

    private func filtered(_ list: [SessionFileEdits]) -> [SessionFileEdits] {
        search.isEmpty ? list : list.filter { $0.path.localizedCaseInsensitiveContains(search) }
    }
}

/// A file of the list: its name, then its folder and edit count; the full path on hover.
private struct SessionFileRow: View {
    let file: SessionFileEdits
    let isSelected: Bool
    let select: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 2) {
                Text((file.path as NSString).lastPathComponent)
                    .cmuxFont(size: 13, weight: .medium)
                    .foregroundStyle(Color.traceText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.dashboard.fileFolderEdits", defaultValue: "%1$@ · %2$lld edits", bundle: .module),
                    ((file.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath,
                    Int64(file.edits)
                ))
                .cmuxFont(size: 11)
                .foregroundStyle(Color.traceSecondary)
                .lineLimit(1)
                .truncationMode(.head)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isSelected ? Color.traceSelection : (isHovering ? Color.traceHover.opacity(0.5) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(file.path)
    }
}
