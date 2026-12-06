import CmuxFoundation
import CmuxTrace
import SwiftUI

/// One past session in three disciplined lines: the title, then provider and folder (or what a live
/// agent is doing), then time, duration and cost in fixed columns. A click opens its details, a
/// double click resumes it; hovering shows Pin and More, in a slot kept free so nothing moves.
struct HistoryRowView: View, Equatable {
    /// Row height.
    static let height: CGFloat = 80
    /// Metric column widths, in points.
    private static let timeWidth: CGFloat = 52
    private static let costWidth: CGFloat = 72

    let value: HistoryRowValue
    let isPresentingDetails: Bool
    /// Whether a hairline closes the row: every row but a day's last.
    let showsSeparator: Bool
    let actions: HistoryRowActions

    @State private var isHovering = false
    @State private var copyFeedback: CopyFeedback?
    @Environment(\.displayScale) private var displayScale

    nonisolated static func == (lhs: HistoryRowView, rhs: HistoryRowView) -> Bool {
        lhs.value == rhs.value && lhs.isPresentingDetails == rhs.isPresentingDetails && lhs.showsSeparator == rhs.showsSeparator
    }

    var body: some View {
        let isEmphasized = isHovering || isPresentingDetails
        VStack(alignment: .leading, spacing: 4) {
            titleLine
            originLine
            metricsLine(isEmphasized: isEmphasized)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                .fill(isPresentingDetails ? Color.traceSelection : (isHovering ? Color.traceControl : Color.clear))
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { actions.resume() }
        .onTapGesture { actions.showDetails() }
        .contextMenu { menuItems }
        .padding(.horizontal, TraceMetrics.rowInset)
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(Color.traceSeparator)
                    .frame(height: 1 / max(displayScale, 1))
                    .padding(.horizontal, 18)
                    .opacity(isEmphasized ? 0 : 1)
            }
        }
        .onHover { isHovering = $0 }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            try? await Task.sleep(for: CopyFeedback.displayDuration)
            copyFeedback = nil
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(String(localized: "trace.history.rowHint", defaultValue: "Opens the details. Double-click resumes the session.", bundle: .module))
        .accessibilityIdentifier("traceHistory.\(value.id.storageKey)")
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            if let live = value.live {
                WorkflowStateGlyph(state: live == .running ? .running : .needsYou, size: 12)
            }
            Text(value.title)
                .cmuxFont(size: 13, weight: .medium)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .truncationMode(.tail)
            if value.isPinned {
                Image(systemName: "star.fill")
                    .cmuxFont(size: 9)
                    .foregroundStyle(Color.traceSecondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Color.clear.frame(width: TraceMetrics.rowButtonSize)
        }
        .frame(height: 16)
        .overlay(alignment: .trailing) {
            if isHovering || isPresentingDetails || copyFeedback != nil {
                HStack(spacing: 2) {
                    TraceIconButton(
                        systemImage: value.isPinned ? "star.fill" : "star",
                        help: value.isPinned
                            ? String(localized: "trace.history.unpin", defaultValue: "Unpin", bundle: .module)
                            : String(localized: "trace.history.pin", defaultValue: "Pin", bundle: .module),
                        tint: value.isPinned ? .traceAccentText : nil,
                        action: actions.togglePin
                    )
                    moreMenu
                }
                .padding(.leading, 6)
                .background(isPresentingDetails ? Color.traceSelection : Color.traceControl)
            }
        }
    }

    private var originLine: some View {
        HStack(spacing: 6) {
            // 14 pt mark in an 18 pt slot; the line keeps its height so rows keep theirs.
            WorkflowProviderMark(provider: value.provider)
                .frame(width: 18)
            Group {
                switch value.live {
                case .running?:
                    Text("\(value.provider.displayName) · \(WorkflowGlyphState.running.word)")
                case .needsYou?:
                    Text("\(value.provider.displayName) · \(WorkflowGlyphState.needsYou.word)")
                case nil:
                    Text("\(value.provider.displayName) · \(value.folder)")
                }
            }
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .frame(height: 16)
        .help(value.folderPath ?? value.folder)
    }

    private func metricsLine(isEmphasized: Bool) -> some View {
        HStack(spacing: 8) {
            Text(value.time)
                .frame(width: Self.timeWidth, alignment: .leading)
            Text(value.duration)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text(value.cost)
                .frame(width: Self.costWidth, alignment: .trailing)
        }
        .cmuxFont(size: 11, monospacedDigit: true)
        .foregroundStyle(isEmphasized ? Color.traceSecondary : Color.traceTertiary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(height: 16)
    }

    private var moreMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: copyFeedback == .copied ? "checkmark" : "ellipsis")
                .cmuxFont(size: 11, weight: .semibold)
                .foregroundStyle(copyFeedback == .copied ? Color.traceSuccess : Color.traceText)
                .frame(width: TraceMetrics.rowButtonSize, height: TraceMetrics.rowButtonSize)
                .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceHover))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
        .accessibilityLabel(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(String(localized: "trace.history.resume", defaultValue: "Resume", bundle: .module), systemImage: "play", action: actions.resume)
        Button(String(localized: "trace.history.details", defaultValue: "Details", bundle: .module), systemImage: "info.circle", action: actions.showDetails)
        Button(
            value.isPinned
                ? String(localized: "trace.history.unpin", defaultValue: "Unpin", bundle: .module)
                : String(localized: "trace.history.pin", defaultValue: "Pin", bundle: .module),
            systemImage: value.isPinned ? "star.slash" : "star",
            action: actions.togglePin
        )
        Button(String(localized: "trace.history.copyChat", defaultValue: "Copy chat", bundle: .module), systemImage: "doc.on.doc") {
            Task { copyFeedback = await actions.copyChat() ? .copied : .nothingToCopy }
        }
        Divider()
        Button(String(localized: "trace.history.revealTranscript", defaultValue: "Show transcript in Finder", bundle: .module), systemImage: "folder", action: actions.revealTranscript)
    }

    private var accessibilityText: String {
        var parts = [value.title, value.provider.displayName]
        switch value.live {
        case .running?: parts.append(WorkflowGlyphState.running.word)
        case .needsYou?: parts.append(WorkflowGlyphState.needsYou.word)
        case nil: parts.append(value.folder)
        }
        parts += [value.time, value.duration, value.cost].filter { !$0.isEmpty }
        if value.isPinned { parts.append(String(localized: "trace.history.pinned", defaultValue: "Pinned", bundle: .module)) }
        return parts.joined(separator: ", ")
    }
}
