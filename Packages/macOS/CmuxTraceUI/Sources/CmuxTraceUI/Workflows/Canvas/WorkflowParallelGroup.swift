import CmuxFoundation
import CmuxTrace
import SwiftUI

/// A parallel block: its split and workers in a labelled box, then the merger below it.
struct WorkflowParallelGroup: View {
    let parallel: ParallelBlock
    let presenter: WorkflowCanvasPresenter
    @Binding var selection: WorkflowSelection?
    /// Adds a worker; nil during a run.
    let addWorker: (() -> Void)?

    var body: some View {
        let split = presenter.node(for: .parallel(parallel))
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                node(.block(parallel.id), systemImage: WorkflowBlockStyle(kind: .parallel).systemImage, content: split, anchorKey: parallel.id)
                WorkflowBranches(columns: parallel.workers.count, side: .fanOut)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(parallel.workers, id: \.id) { worker in
                        node(
                            .worker(parallelID: parallel.id, workerID: worker.id),
                            systemImage: WorkflowBlockStyle(kind: .worker).systemImage,
                            content: presenter.worker(worker, in: parallel),
                            anchorKey: nil
                        )
                        .frame(width: WorkflowCanvasMetrics.workerColumnWidth)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let addWorker {
                        Button(action: addWorker) {
                            Image(systemName: "plus")
                                .cmuxFont(size: 9, weight: .bold)
                                .foregroundStyle(Color.traceSecondary)
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(Color.traceSeparator, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "trace.workflow.addWorker", defaultValue: "Add a worker", bundle: .module))
                        .offset(x: 30, y: WorkflowCanvasMetrics.nodeDiameter / 2 - 10)
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 26)
            .padding(.bottom, 14)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.surfaceRadius, style: .continuous)
                    .strokeBorder(Color.traceSeparator)
            )
            .overlay(alignment: .topLeading) {
                Text(WorkflowBlockStyle(kind: .parallel).name)
                    .cmuxFont(size: 11, weight: .medium)
                    .foregroundStyle(Color.traceSecondary)
                    .padding(.horizontal, 6)
                    .background(Color.traceCanvas)
                    .offset(x: 18, y: -7)
            }
            .transformAnchorPreference(key: WorkflowNodeAnchors.self, value: .bounds) { anchors, bounds in
                anchors[WorkflowNodeAnchors.groupKey(parallel.id)] = bounds
            }
            WorkflowBranches(columns: parallel.workers.count, side: .fanIn)
            node(
                .merger(parallelID: parallel.id),
                systemImage: "arrow.triangle.merge",
                content: presenter.merger(of: parallel),
                anchorKey: nil
            )
        }
    }

    private func node(_ target: WorkflowSelection, systemImage: String, content: WorkflowCanvasPresenter.Node, anchorKey: String?) -> some View {
        Button {
            selection = selection == target ? nil : target
        } label: {
            WorkflowNodeView(
                systemImage: systemImage,
                title: content.title,
                subtitle: content.subtitle,
                state: content.state,
                isSelected: selection == target,
                labelWidth: WorkflowCanvasMetrics.workerColumnWidth - 8,
                anchorKey: anchorKey
            )
        }
        .buttonStyle(.plain)
    }
}
