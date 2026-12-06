internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The workflow canvas: Start, the blocks top to bottom, End. While editing, a button between
/// steps inserts a block; the judge sits beside the blocks it checks; parallel blocks are boxed;
/// loops and skips are dashed arrows. Clicking a node selects it for the inspector beside the canvas.
///
/// The flow floats on an endless grid: two fingers pan it in any direction, pinching zooms around
/// the pointer, dragging the background moves it, and it opens fitted to the view.
struct WorkflowCanvas: View {
    let workflow: Workflow
    /// The run shown, nil while editing.
    let run: WorkflowRunState?
    @Binding var selection: WorkflowSelection?
    /// Inserts a block of a kind at an index; nil during a run.
    let insert: ((WorkflowBlockKind, Int) -> Void)?
    /// Adds a worker to a parallel block; nil during a run.
    let addWorker: ((String) -> Void)?
    /// Where this window left each canvas.
    let cameras: WorkflowCanvasCameraStore

    @State private var camera = WorkflowCanvasCamera()
    @State private var contentSize: CGSize = .zero
    @State private var placedWorkflowID: String?
    @State private var dragOrigin: CGPoint?

    private let format = TraceFormat()

    var body: some View {
        let presenter = WorkflowCanvasPresenter(workflow: workflow, run: run, format: format)
        GeometryReader { proxy in
            let viewport = proxy.size
            ZStack(alignment: .topLeading) {
                WorkflowCanvasGrid(offset: camera.offset, scale: camera.scale)
                    .onHover { inside in
                        if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                    }
                    .gesture(backgroundDrag(viewport: viewport))
                flow(presenter)
                    .padding(.vertical, 40)
                    .padding(.horizontal, 240)
                    .overlayPreferenceValue(WorkflowNodeAnchors.self) { anchors in
                        GeometryReader { flowProxy in
                            WorkflowCanvasArrows(workflow: workflow, frames: anchors.mapValues { flowProxy[$0] })
                        }
                    }
                    .fixedSize()
                    .background(GeometryReader { flowProxy in
                        Color.clear.preference(key: WorkflowCanvasContentSize.self, value: flowProxy.size)
                    })
                    .scaleEffect(camera.scale, anchor: .topLeading)
                    .offset(x: camera.offset.x, y: camera.offset.y)
                WorkflowCanvasEventCatcher(
                    pan: { delta in move(camera.panned(by: delta), viewport: viewport) },
                    zoom: { factor, point in move(camera.zoomed(by: factor, around: point), viewport: viewport) },
                    toggleFit: { point in toggleFit(around: point, viewport: viewport) }
                )
            }
            .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .onPreferenceChange(WorkflowCanvasContentSize.self) { size in
                contentSize = size
                placeIfNeeded(viewport: viewport)
            }
            .onChange(of: workflow.id) { _, _ in placeIfNeeded(viewport: viewport) }
            .overlay(alignment: .bottomTrailing) {
                WorkflowZoomControls(
                    scale: camera.scale,
                    zoom: { target in move(camera.scaled(to: target, viewport: viewport), viewport: viewport) },
                    fit: {
                        withAnimation(.easeOut(duration: 0.18)) { camera = .fitting(content: contentSize, viewport: viewport) }
                        cameras.remember(camera, for: cameraKey)
                    }
                )
                .padding(16)
            }
        }
    }

    /// The key a canvas's position is remembered under: the workflow, or the run.
    private var cameraKey: String {
        run.map { "run:\($0.runID)" } ?? "workflow:\(workflow.id)"
    }

    /// Places the flow when a workflow shows: where it was left, else as it opens the first time.
    private func placeIfNeeded(viewport: CGSize) {
        guard placedWorkflowID != cameraKey, contentSize != .zero, viewport != .zero else { return }
        placedWorkflowID = cameraKey
        camera = cameras.camera(for: cameraKey) ?? .opening(content: contentSize, viewport: viewport)
    }

    private func move(_ next: WorkflowCanvasCamera, viewport: CGSize) {
        camera = next.clamped(content: contentSize, viewport: viewport)
        cameras.remember(camera, for: cameraKey)
    }

    /// Fit when zoomed in or out, actual size around the point when already fitted.
    private func toggleFit(around point: CGPoint, viewport: CGSize) {
        let fitted = WorkflowCanvasCamera.fitting(content: contentSize, viewport: viewport)
        withAnimation(.easeOut(duration: 0.2)) {
            if abs(camera.scale - fitted.scale) < 0.01 {
                camera = camera.zoomed(by: 1 / camera.scale, around: point).clamped(content: contentSize, viewport: viewport)
            } else {
                camera = fitted
            }
        }
        cameras.remember(camera, for: cameraKey)
    }

    /// Dragging the empty background moves the flow, under a closed hand.
    private func backgroundDrag(viewport: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if dragOrigin == nil { NSCursor.closedHand.push() }
                let origin = dragOrigin ?? camera.offset
                dragOrigin = origin
                move(
                    WorkflowCanvasCamera(scale: camera.scale, offset: CGPoint(x: origin.x + value.translation.width, y: origin.y + value.translation.height)),
                    viewport: viewport
                )
            }
            .onEnded { _ in
                if dragOrigin != nil { NSCursor.pop() }
                dragOrigin = nil
            }
    }

    private func flow(_ presenter: WorkflowCanvasPresenter) -> some View {
        VStack(spacing: 0) {
            WorkflowNodeView(
                systemImage: "play.fill",
                title: String(localized: "trace.workflow.start", defaultValue: "Start", bundle: .module),
                subtitle: presenter.startSubtitle,
                state: run == nil ? .idle : .done,
                diameter: WorkflowCanvasMetrics.endpointDiameter,
                anchorKey: "start"
            )
            connector(at: 0)
            ForEach(Array(workflow.blocks.enumerated()), id: \.element.id) { index, block in
                blockView(block, presenter: presenter)
                connector(at: index + 1)
            }
            WorkflowNodeView(
                systemImage: "stop.fill",
                title: String(localized: "trace.workflow.end", defaultValue: "End", bundle: .module),
                subtitle: "",
                state: presenter.endState,
                diameter: WorkflowCanvasMetrics.endpointDiameter,
                anchorKey: "end"
            )
        }
    }

    private func connector(at index: Int) -> some View {
        WorkflowConnector(insert: insert.map { insert in { kind in insert(kind, index) } })
    }

    @ViewBuilder
    private func blockView(_ block: WorkflowBlock, presenter: WorkflowCanvasPresenter) -> some View {
        if case let .parallel(parallel) = block {
            WorkflowParallelGroup(
                parallel: parallel,
                presenter: presenter,
                selection: $selection,
                addWorker: addWorker.map { add in { add(parallel.id) } }
            )
        } else {
            let content = presenter.node(for: block)
            let target = WorkflowSelection.block(block.id)
            Button {
                selection = selection == target ? nil : target
            } label: {
                WorkflowNodeView(
                    systemImage: WorkflowBlockStyle(kind: block.kind).systemImage,
                    title: content.title,
                    subtitle: content.subtitle,
                    state: content.state,
                    isSelected: selection == target,
                    anchorKey: block.id
                )
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                if case .worker = block {
                    WorkflowOrchestratorBadge(state: orchestratorState(for: block.id))
                        .offset(
                            x: (WorkflowCanvasMetrics.labelWidth + WorkflowCanvasMetrics.nodeDiameter) / 2,
                            y: (WorkflowCanvasMetrics.nodeDiameter - WorkflowCanvasMetrics.orchestratorDiameter) / 2
                        )
                }
            }
        }
    }

    /// The orchestrator's look beside a worker: its verdict once it judged, judging while it does.
    private func orchestratorState(for blockID: String) -> WorkflowNodeState {
        guard let blockRun = run?.blockRun(blockID) else { return run == nil ? .idle : .pending }
        switch blockRun.status {
        case .judging: return .judging
        case .done: return .done
        case .stuck: return .needsYou
        case .failed: return .failed
        default: return .pending
        }
    }
}
