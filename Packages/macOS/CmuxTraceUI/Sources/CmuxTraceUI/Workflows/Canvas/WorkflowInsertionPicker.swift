import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The picker the plus button opens: a search field that has focus, then the steps in four groups.
///
/// Up and Down move the highlight, Return inserts it, Escape closes the picker. Search matches
/// names, descriptions and older technical names such as "map" or "evaluator".
struct WorkflowInsertionPicker: View {
    /// Picker width and tallest height, in points.
    static let width: CGFloat = 360
    static let maxHeight: CGFloat = 480

    let choose: (WorkflowBlockKind) -> Void
    let dismiss: () -> Void

    @State private var query = ""
    @State private var highlighted: WorkflowBlockKind?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let groups = matchingGroups
        let kinds = groups.flatMap(\.kinds)
        VStack(spacing: 8) {
            searchField(kinds: kinds)
            if kinds.isEmpty {
                Text(String(localized: "trace.library.noMatch", defaultValue: "No step matches.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(groups) { group in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(group.title)
                                        .cmuxFont(size: 11, weight: .semibold)
                                        .foregroundStyle(Color.traceTertiary)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22, alignment: .bottomLeading)
                                    ForEach(group.kinds, id: \.self) { kind in
                                        WorkflowInsertionRow(
                                            style: WorkflowBlockStyle(kind: kind),
                                            isHighlighted: kind == (highlighted ?? kinds.first)
                                        ) {
                                            choose(kind)
                                        }
                                        .id(kind)
                                        .onHover { if $0 { highlighted = kind } }
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: highlighted) { _, kind in
                        if let kind { proxy.scrollTo(kind) }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .frame(maxHeight: Self.maxHeight)
        .onAppear { isSearchFocused = true }
    }

    private func searchField(kinds: [WorkflowBlockKind]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .cmuxFont(size: 12, weight: .medium)
                .foregroundStyle(Color.traceTertiary)
            TextField(String(localized: "trace.library.search", defaultValue: "Search steps", bundle: .module), text: $query)
                .textFieldStyle(.plain)
                .cmuxFont(size: 13)
                .focused($isSearchFocused)
                .onSubmit {
                    if let kind = highlighted.flatMap({ kinds.contains($0) ? $0 : nil }) ?? kinds.first { choose(kind) }
                }
                .onKeyPress(.downArrow) {
                    highlighted = step(kinds, by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    highlighted = step(kinds, by: -1)
                    return .handled
                }
                .onExitCommand(perform: dismiss)
                .onChange(of: query) { _, _ in highlighted = nil }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceField))
        .overlay(
            RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                .strokeBorder(isSearchFocused ? Color.traceAccent.opacity(0.7) : Color.traceSeparator, lineWidth: 1)
        )
    }

    /// The kind `offset` rows from the highlighted one, staying within the list.
    private func step(_ kinds: [WorkflowBlockKind], by offset: Int) -> WorkflowBlockKind? {
        guard !kinds.isEmpty else { return nil }
        let current = highlighted.flatMap { kinds.firstIndex(of: $0) } ?? 0
        return kinds[min(max(current + offset, 0), kinds.count - 1)]
    }

    /// Groups whose kinds match the search, empty groups left out.
    private var matchingGroups: [WorkflowInsertionGroup] {
        let terms = query.trimmingCharacters(in: .whitespaces)
        guard !terms.isEmpty else { return WorkflowInsertionGroup.all }
        return WorkflowInsertionGroup.all.compactMap { group in
            let kinds = group.kinds.filter { kind in
                let style = WorkflowBlockStyle(kind: kind)
                return ([style.name, style.summary] + style.searchAliases).contains { $0.localizedCaseInsensitiveContains(terms) }
            }
            return kinds.isEmpty ? nil : WorkflowInsertionGroup(id: group.id, title: group.title, kinds: kinds)
        }
    }
}

/// One step of the picker: a monochrome symbol, its name and what it does.
private struct WorkflowInsertionRow: View {
    let style: WorkflowBlockStyle
    let isHighlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: style.systemImage)
                    .cmuxFont(size: 16)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(style.name)
                        .cmuxFont(size: 13, weight: .semibold)
                        .foregroundStyle(Color.traceText)
                    Text(style.summary)
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(isHighlighted ? Color.traceSelection : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.name)
        .accessibilityHint(style.summary)
    }
}
