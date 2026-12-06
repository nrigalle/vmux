import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A run's steps as a timeline: when each started, how long it took, how it ended, and its output
/// or reason on demand.
struct WorkflowRunActivity: View {
    let run: WorkflowRunState

    @State private var expanded: Set<String> = []
    private let format = TraceFormat()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(run.workflowSnapshot.blocks, id: \.id) { block in
                    if let blockRun = run.blockRun(block.id), blockRun.status != .pending {
                        row(block, blockRun)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.traceCanvas)
    }

    private func row(_ block: WorkflowBlock, _ blockRun: BlockRun) -> some View {
        let state = WorkflowGlyphState(blockRun.status)
        let isExpanded = expanded.contains(block.id)
        let details = [blockRun.stuckReason, blockRun.failureReason, blockRun.resolvedOutput ?? blockRun.logTail]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard !details.isEmpty else { return }
                if isExpanded { expanded.remove(block.id) } else { expanded.insert(block.id) }
            } label: {
                HStack(spacing: 10) {
                    Text(blockRun.startedAtMs.map { Date(timeIntervalSince1970: $0 / 1_000).formatted(.dateTime.hour().minute().second()) } ?? "")
                        .cmuxFont(size: 11, monospacedDigit: true)
                        .foregroundStyle(Color.traceTertiary)
                        .lineLimit(1)
                        .frame(width: SessionTimelineTable.timeWidth, alignment: .leading)
                    WorkflowStateGlyph(state: state)
                    Text(block.name)
                        .cmuxFont(size: 13, weight: .medium)
                        .foregroundStyle(Color.traceText)
                        .lineLimit(1)
                    Text(state.word)
                        .cmuxFont(size: 12)
                        .foregroundStyle(state.tint)
                    Spacer(minLength: 8)
                    if let start = blockRun.startedAtMs, let end = blockRun.endedAtMs {
                        Text(format.duration((end - start) / 1_000))
                            .cmuxFont(size: 12, monospacedDigit: true)
                            .foregroundStyle(Color.traceSecondary)
                    }
                    if !details.isEmpty {
                        Image(systemName: "chevron.right")
                            .cmuxFont(size: 10, weight: .semibold)
                            .foregroundStyle(Color.traceTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                }
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                Text(details.joined(separator: "\n\n"))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceSurface))
                    .padding(.leading, SessionTimelineTable.timeWidth + 10)
                    .padding(.bottom, 8)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.traceSeparator.opacity(0.5)).frame(height: 1) }
    }
}
