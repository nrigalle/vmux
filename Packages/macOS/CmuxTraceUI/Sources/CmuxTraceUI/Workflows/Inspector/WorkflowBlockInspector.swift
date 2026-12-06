import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The inspector beside the canvas that edits the selected node: its kind and name, what is wrong
/// with it, its fields, and moving or deleting it. Changes apply as they are typed.
struct WorkflowBlockInspector: View {
    /// What the inspector changes in the workflow.
    struct Actions {
        let update: (WorkflowBlock) -> Void
        let remove: (String) -> Void
        let move: (_ blockID: String, _ offset: Int) -> Void
        let select: (WorkflowSelection?) -> Void
    }

    let workflow: Workflow
    let selection: WorkflowSelection
    let actions: Actions

    var body: some View {
        if let index = workflow.index(ofBlock: selection.blockID) {
            let block = workflow.blocks[index]
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        content(block, index: index)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .frame(maxHeight: .infinity)
                Rectangle().fill(Color.traceSeparator).frame(height: 1)
                footer(block, index: index)
                    .padding(.horizontal, 12)
                    .frame(height: 48)
            }
            .cmuxFontMagnificationEnvironment()
        }
    }

    @ViewBuilder
    private func content(_ block: WorkflowBlock, index: Int) -> some View {
        switch (selection, block) {
        case let (.worker(_, workerID), .parallel(parallel)):
            if let worker = parallel.workers.first(where: { $0.id == workerID }) {
                header(
                    kind: String.localizedStringWithFormat(
                        String(localized: "trace.inspector.workerOf", defaultValue: "Worker of %@", bundle: .module),
                        parallel.name
                    ),
                    systemImage: WorkflowBlockStyle(kind: .worker).systemImage,
                    name: Binding { worker.name } set: { name in
                        var copy = worker
                        copy.name = name
                        replace(copy, in: parallel)
                    }
                )
                WorkerInspector(worker: worker) { replace($0, in: parallel) }
            }
        case let (.merger, .parallel(parallel)):
            header(
                kind: String(localized: "trace.workflow.merger", defaultValue: "Merge results", bundle: .module),
                systemImage: "arrow.triangle.merge",
                name: nil
            )
            let edit = InspectorBinding(block: parallel) { actions.update(.parallel($0)) }
            InspectorField(
                label: String(localized: "trace.inspector.mergerGoal", defaultValue: "Merger goal", bundle: .module),
                hint: String(localized: "trace.inspector.mergerGoalHint", defaultValue: "One session reads every worker's result and does this.", bundle: .module)
            ) {
                InspectorTextBox(text: edit(\.mergerGoal))
            }
            InspectorRunnerFields(
                agentID: edit(\.mergerAgentID),
                model: edit(\.mergerModel),
                stepName: parallel.name,
                label: String(localized: "trace.inspector.mergerAgent", defaultValue: "Merged by", bundle: .module)
            )
        default:
            let style = WorkflowBlockStyle(kind: block.kind)
            header(kind: style.name, systemImage: style.systemImage, name: Binding { block.name } set: { actions.update(block.renamed($0)) })
            problems(of: block)
            fields(block, index: index)
        }
    }

    @ViewBuilder
    private func fields(_ block: WorkflowBlock, index: Int) -> some View {
        switch block {
        case let .worker(worker): WorkerInspector(worker: worker) { actions.update(.worker($0)) }
        case let .parallel(parallel):
            ParallelInspector(parallel: parallel, update: { actions.update(.parallel($0)) }) { workerID in
                actions.select(.worker(parallelID: parallel.id, workerID: workerID))
            }
        case let .loop(loop): LoopInspector(loop: loop, earlierBlocks: Array(workflow.blocks[..<index])) { actions.update(.loop($0)) }
        case let .script(script): ScriptInspector(script: script) { actions.update(.script($0)) }
        case let .http(request): HTTPInspector(request: request) { actions.update(.http($0)) }
        case let .file(file): FileInspector(file: file) { actions.update(.file($0)) }
        case let .condition(condition):
            ConditionInspector(condition: condition, laterBlocks: Array(workflow.blocks[(index + 1)...])) { actions.update(.condition($0)) }
        case let .wait(wait): WaitInspector(wait: wait) { actions.update(.wait($0)) }
        case let .reduce(reduce): ReduceInspector(reduce: reduce) { actions.update(.reduce($0)) }
        case let .llm(llm): LLMInspector(llm: llm) { actions.update(.llm($0)) }
        case let .evaluator(evaluator): EvaluatorInspector(evaluator: evaluator) { actions.update(.evaluator($0)) }
        case let .map(map): MapInspector(map: map) { actions.update(.map($0)) }
        case let .pool(pool): PoolInspector(pool: pool) { actions.update(.pool($0)) }
        case let .approval(approval): ApprovalInspector(approval: approval) { actions.update(.approval($0)) }
        case let .input(input): InputInspector(input: input) { actions.update(.input($0)) }
        case let .message(message):
            MessageInspector(message: message, earlierBlocks: Array(workflow.blocks[..<index])) { actions.update(.message($0)) }
        }
    }

    private func header(kind: String, systemImage: String, name: Binding<String>?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(kind, systemImage: systemImage)
                .cmuxFont(size: 11, weight: .medium)
                .foregroundStyle(Color.traceTertiary)
            if let name {
                TextField(String(localized: "trace.inspector.name", defaultValue: "Name", bundle: .module), text: name)
                    .textFieldStyle(.plain)
                    .cmuxFont(size: 15, weight: .semibold)
                    .foregroundStyle(Color.traceText)
            }
        }
    }

    @ViewBuilder
    private func problems(of block: WorkflowBlock) -> some View {
        let problems = WorkflowValidator().errors(in: workflow).filter { $0.blockID == block.id }
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(problems, id: \.self) { problem in
                    Label(problem.message, systemImage: "exclamationmark.triangle")
                        .cmuxFont(size: 11)
                        .foregroundStyle(Color.traceAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func footer(_ block: WorkflowBlock, index: Int) -> some View {
        HStack(spacing: 4) {
            if case let .worker(parallelID, workerID) = selection, case let .parallel(parallel) = block {
                Button(String(localized: "trace.inspector.removeWorker", defaultValue: "Remove worker", bundle: .module), role: .destructive) {
                    var copy = parallel
                    copy.workers.removeAll { $0.id == workerID }
                    actions.select(.block(parallelID))
                    actions.update(.parallel(copy))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.traceError)
                .disabled(parallel.workers.count <= 1)
                Spacer(minLength: 0)
            } else {
                TraceIconButton(systemImage: "chevron.up", help: String(localized: "trace.inspector.moveUp", defaultValue: "Move up", bundle: .module)) {
                    actions.move(block.id, -1)
                }
                .disabled(index == 0)
                TraceIconButton(systemImage: "chevron.down", help: String(localized: "trace.inspector.moveDown", defaultValue: "Move down", bundle: .module)) {
                    actions.move(block.id, 1)
                }
                .disabled(index == workflow.blocks.count - 1)
                Spacer(minLength: 8)
                Menu {
                    Button(String(localized: "trace.inspector.deleteStep", defaultValue: "Delete step", bundle: .module), systemImage: "trash", role: .destructive) {
                        actions.select(nil)
                        actions.remove(block.id)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .cmuxFont(size: 12, weight: .semibold)
                        .foregroundStyle(Color.traceText)
                        .frame(width: TraceMetrics.controlHeight, height: TraceMetrics.controlHeight)
                        .background(RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous).fill(Color.traceControl))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "trace.dashboard.more", defaultValue: "More", bundle: .module))
            }
        }
        .cmuxFont(size: 12)
    }

    private func replace(_ worker: WorkerBlock, in parallel: ParallelBlock) {
        var copy = parallel
        guard let index = copy.workers.firstIndex(where: { $0.id == worker.id }) else { return }
        copy.workers[index] = worker
        actions.update(.parallel(copy))
    }
}
