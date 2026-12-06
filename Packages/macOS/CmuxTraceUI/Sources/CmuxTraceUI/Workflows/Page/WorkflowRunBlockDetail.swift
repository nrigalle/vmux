internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The inspector of a node during a run: its state, what it waits for and the way to answer, its
/// latest output, and its session.
struct WorkflowRunBlockDetail: View {
    /// What the popover's buttons do.
    struct Actions {
        /// Brings the selection's live session forward.
        let reveal: (WorkflowSelection) -> Void
        let approve: (String) -> Void
        let fillInput: (InputBlock) -> Void
    }

    /// The facts the popover shows, gathered from a block, a worker or a merger.
    private struct Facts {
        let title: String
        let kind: String
        let status: BlockStatus
        let sessions: [BlockSessionRecord]
        let waitReason: String?
        let failureReason: String?
        let output: String?
        let log: String?
        let startedAtMs: Double?
        let endedAtMs: Double?
    }

    let run: WorkflowRunState
    let selection: WorkflowSelection
    let actions: Actions

    @State private var didCopy = false
    private let format = TraceFormat()

    var body: some View {
        if let facts {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(facts.title)
                            .cmuxFont(size: 15, weight: .semibold)
                            .foregroundStyle(Color.traceText)
                        Text(facts.kind)
                            .cmuxFont(size: 12)
                            .foregroundStyle(Color.traceSecondary)
                    }
                    stateLine(facts)
                    if let reason = facts.waitReason, facts.status == .stuck {
                        answerSection(reason: reason)
                    }
                    if let reason = facts.failureReason, facts.status == .failed {
                        textBox(reason, tint: .traceError)
                    }
                    if let output = facts.output ?? facts.log, !output.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(facts.status == .running
                                ? String(localized: "trace.workflow.liveOutput", defaultValue: "Live output", bundle: .module)
                                : String(localized: "trace.workflow.output", defaultValue: "Output", bundle: .module))
                                .cmuxFont(size: 11, weight: .semibold)
                                .foregroundStyle(Color.traceSecondary)
                            ScrollView {
                                Text(output)
                                    .cmuxFont(size: 11, design: .monospaced)
                                    .foregroundStyle(Color.traceText)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .frame(maxHeight: 180)
                            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(Color.black.opacity(0.35)))
                        }
                    }
                    if let session = facts.sessions.last {
                        Divider().overlay(Color.traceSeparator)
                        sessionRow(session, facts: facts)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .cmuxFontMagnificationEnvironment()
        }
    }

    private func stateLine(_ facts: Facts) -> some View {
        let state = WorkflowNodeState(facts.status)
        var parts = [state.word ?? ""]
        if let start = facts.startedAtMs {
            let end = facts.endedAtMs ?? Date().timeIntervalSince1970 * 1_000
            parts.append(format.duration((end - start) / 1_000))
        }
        return HStack(spacing: 6) {
            Circle().fill(state.tint ?? Color.traceMuted).frame(width: 6, height: 6)
            Text(parts.joined(separator: " · "))
                .cmuxFont(size: 12, weight: .medium)
                .foregroundStyle(state.tint ?? Color.traceSecondary)
        }
    }

    @ViewBuilder
    private func answerSection(reason: String) -> some View {
        textBox(reason, tint: .traceAttention)
        switch run.workflowSnapshot.block(withID: selection.blockID) {
        case .approval?:
            Button(String(localized: "trace.workflow.approve", defaultValue: "Approve and continue", bundle: .module)) {
                actions.approve(selection.blockID)
            }
            .buttonStyle(TraceButtonStyle(kind: .primary))
            .frame(maxWidth: .infinity)
        case let .input(input)?:
            Button(String(localized: "trace.workflow.fillTable", defaultValue: "Fill in the table", bundle: .module)) {
                actions.fillInput(input)
            }
            .buttonStyle(TraceButtonStyle(kind: .primary))
        default:
            Button(String(localized: "trace.workflow.openTerminal", defaultValue: "Open terminal to answer", bundle: .module)) {
                actions.reveal(selection)
            }
            .buttonStyle(TraceButtonStyle(kind: .primary))
            Text(String(localized: "trace.workflow.answerNote", defaultValue: "The orchestrator checks again after Claude's next turn.", bundle: .module))
                .cmuxFont(size: 11)
                .foregroundStyle(Color.traceTertiary)
        }
    }

    private func textBox(_ text: String, tint: Color) -> some View {
        Text(text)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceText)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius).fill(tint.opacity(0.14)))
    }

    private func sessionRow(_ session: BlockSessionRecord, facts: Facts) -> some View {
        HStack(spacing: 8) {
            Text(String(localized: "trace.workflow.session", defaultValue: "Session", bundle: .module))
                .cmuxFont(size: 12)
                .foregroundStyle(Color.traceTertiary)
            Text(session.sessionID.prefix(8))
                .cmuxFont(size: 12, design: .monospaced)
                .foregroundStyle(Color.traceSecondary)
                .help(session.sessionID)
            Spacer(minLength: 8)
            if facts.status == .running || facts.status == .stuck {
                Button(String(localized: "trace.workflow.showTerminal", defaultValue: "Show terminal", bundle: .module)) {
                    actions.reveal(selection)
                }
                .buttonStyle(TraceButtonStyle(kind: .secondary))
            }
            Button(didCopy
                ? String(localized: "trace.history.copied", defaultValue: "Copied", bundle: .module)
                : String(localized: "trace.workflow.copyID", defaultValue: "Copy", bundle: .module)) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(session.sessionID, forType: .string)
                didCopy = true
            }
            .buttonStyle(TraceButtonStyle(kind: .secondary))
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: CopyFeedback.displayDuration)
                didCopy = false
            }
        }
    }

    /// What the selection's block, worker or merger recorded.
    private var facts: Facts? {
        guard let block = run.workflowSnapshot.block(withID: selection.blockID) else { return nil }
        let blockRun = run.blockRun(selection.blockID)
        let presenter = WorkflowCanvasPresenter(workflow: run.workflowSnapshot, run: run, format: format)
        switch selection {
        case let .worker(_, workerID):
            guard case let .parallel(parallel) = block, let worker = parallel.workers.first(where: { $0.id == workerID }) else { return nil }
            let workerRun = blockRun?.parallel?.workerRuns.first { $0.workerBlockID == workerID }
            return Facts(
                title: worker.name,
                kind: kindLine(WorkflowBlockStyle(kind: .worker).name, sessions: workerRun?.sessions ?? [], model: presenter.modelName(worker.model)),
                status: workerRun?.status ?? .pending,
                sessions: workerRun?.sessions ?? [],
                waitReason: workerRun?.stuckReason,
                failureReason: workerRun?.failureReason,
                output: workerRun?.sessions.last.flatMap { $0.workerOutput ?? $0.summary },
                log: nil,
                startedAtMs: workerRun?.startedAtMs,
                endedAtMs: workerRun?.endedAtMs
            )
        case .merger:
            guard case let .parallel(parallel) = block else { return nil }
            let state = blockRun?.parallel
            return Facts(
                title: String(localized: "trace.workflow.merger", defaultValue: "Merge results", bundle: .module),
                kind: kindLine(String(localized: "trace.workflow.mergerKind", defaultValue: "Merger", bundle: .module), sessions: state?.mergerSessions ?? [], model: presenter.modelName(parallel.mergerModel)),
                status: state?.mergerStatus ?? .pending,
                sessions: state?.mergerSessions ?? [],
                waitReason: state?.mergerStuckReason,
                failureReason: blockRun?.failureReason,
                output: state?.mergerSessions.last.flatMap { $0.workerOutput ?? $0.summary },
                log: nil,
                startedAtMs: state?.mergerSessions.first?.startedAtMs,
                endedAtMs: state?.mergerSessions.last?.endedAtMs
            )
        case .block:
            return Facts(
                title: block.name,
                kind: kindLine(WorkflowBlockStyle(kind: block.kind).name, sessions: blockRun?.sessions ?? [], model: nil),
                status: blockRun?.status ?? .pending,
                sessions: blockRun?.sessions ?? [],
                waitReason: blockRun?.stuckReason,
                failureReason: blockRun?.failureReason,
                output: blockRun?.resolvedOutput,
                log: blockRun?.logTail,
                startedAtMs: blockRun?.startedAtMs,
                endedAtMs: blockRun?.endedAtMs
            )
        }
    }

    private func kindLine(_ kind: String, sessions: [BlockSessionRecord], model: String?) -> String {
        var parts = [kind]
        if let iteration = sessions.last?.iteration, iteration > 0 {
            parts.append(String.localizedStringWithFormat(
                String(localized: "trace.workflow.iteration", defaultValue: "iteration %lld", bundle: .module),
                Int64(iteration)
            ))
        }
        if let model { parts.append(model) }
        return parts.joined(separator: " · ")
    }
}
