public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// The Workflows page of the main area: the selected workflow's toolbar over its canvas, either its
/// definition to edit or one of its runs to follow and answer.
public struct WorkflowPage: View {
    private let model: TraceSidebarModel
    private let workflows: TraceWorkflowsModel

    /// Width of the inspector beside the canvas.
    static let inspectorWidth: CGFloat = 336
    /// Content width below which the inspector replaces the canvas.
    static let inspectorBreakpoint: CGFloat = 960

    @State private var selection: WorkflowSelection?
    @State private var isChoosingFolder = false
    @State private var pendingInput: WorkflowPendingInput?
    @State private var undoDeletion: WorkflowDeletedBlock?
    @State private var agentPanel: WorkflowAgentPanel?
    @State private var codexModels: [AgentModelOption] = []
    @State private var cameras = WorkflowCanvasCameraStore()
    private let loadCodexModels: () async -> [AgentModelOption]

    /// Creates the page.
    /// - Parameters:
    ///   - model: The window's sidebar state: which workflow, which mode, which run.
    ///   - workflows: The app's workflows and runs.
    ///   - codexModels: Reads the models the installed Codex offers, for its agents.
    public init(model: TraceSidebarModel, workflows: TraceWorkflowsModel, codexModels: @escaping () async -> [AgentModelOption] = { [] }) {
        self.model = model
        self.workflows = workflows
        loadCodexModels = codexModels
    }

    public var body: some View {
        Group {
            if let id = model.selectedWorkflowID, let workflow = workflows.workflow(id) {
                page(workflow)
                    .onChange(of: id) { _, _ in
                        selection = nil
                        agentPanel = nil
                    }
                    .onChange(of: model.workflowMode) { _, mode in
                        selection = nil
                        if mode == .runs { agentPanel = nil }
                    }
                    .onChange(of: model.selectedRunID) { _, _ in selection = nil }
                    .onChange(of: selection) { _, newSelection in
                        if newSelection != nil, case .roster? = agentPanel { agentPanel = nil }
                    }
                    .task { codexModels = await loadCodexModels() }
                    .sheet(isPresented: $isChoosingFolder) {
                        WorkflowRunFolderSheet(initialFolder: workflows.folder(for: id) ?? "") { folder in
                            isChoosingFolder = false
                            start(id, in: folder)
                        } cancel: {
                            isChoosingFolder = false
                        }
                    }
                    .sheet(item: $pendingInput) { input in
                        WorkflowInputSheet(block: input.block) { rows in
                            pendingInput = nil
                            Task { await workflows.submitInput(input.runID, blockID: input.block.id, rows: rows) }
                        } cancel: {
                            pendingInput = nil
                        }
                    }
            } else {
                WorkflowsEmptyPage {
                    Task {
                        guard let id = await workflows.create(named: Self.newWorkflowName) else { return }
                        model.selectedWorkflowID = id
                        model.workflowMode = .definition
                    }
                }
            }
        }
        .coordinateSpace(name: WorkflowTerminalWindow.pageSpace)
        .cmuxFontMagnificationEnvironment()
    }

    /// A followed run gets the run view, whose Live tab shows the terminals through the page;
    /// the definition and the run list get the workflow toolbar.
    @ViewBuilder
    private func page(_ workflow: Workflow) -> some View {
        let runs = workflows.runs(of: workflow.id)
        if model.workflowMode == .runs, let runID = model.selectedRunID, let run = runs.first(where: { $0.runID == runID }) {
            WorkflowRunView(
                model: model,
                workflowName: workflow.name,
                run: run,
                cost: cost(of: run),
                selection: $selection,
                toolbarActions: runToolbarActions(run),
                reveal: { target in
                    Task { await workflows.reveal(run.runID, blockID: target.blockID, slot: target.sessionSlot) }
                },
                graph: { content(workflow) }
            )
        } else {
            VStack(spacing: 0) {
                WorkflowToolbar(
                    workflow: workflow,
                    mode: modeBinding,
                    runs: runs,
                    hasChanges: workflows.hasChanges(workflow.id),
                    actions: toolbarActions(workflow.id)
                )
                Divider().overlay(Color.traceSeparator)
                if model.workflowMode == .runs {
                    WorkflowRunList(runs: runs, cost: cost(of:), open: openRun, runWorkflow: {
                        if let folder = workflows.folder(for: workflow.id) {
                            start(workflow.id, in: folder)
                        } else {
                            isChoosingFolder = true
                        }
                    }, fixDefinition: { model.workflowMode = .definition })
                } else {
                    content(workflow)
                }
            }
            .background(Color.traceCanvas)
        }
    }

    /// API-equivalent cost of the sessions a run started, as far as the history has priced them.
    private func cost(of run: WorkflowRunState) -> String {
        var sessionIDs = Set<String>()
        for block in run.blocks {
            block.sessions.forEach { sessionIDs.insert($0.sessionID) }
            if let orchestrator = block.orchestratorSessionID { sessionIDs.insert(orchestrator) }
            block.parallel?.workerRuns.forEach { worker in worker.sessions.forEach { sessionIDs.insert($0.sessionID) } }
            block.parallel?.mergerSessions.forEach { sessionIDs.insert($0.sessionID) }
        }
        var total = 0.0
        var isComplete = true
        var priced = 0
        for id in sessionIDs {
            guard let summary = model.sessions.session(SessionID(provider: .claude, nativeID: id))
                ?? model.sessions.session(SessionID(provider: .codex, nativeID: id)) else { continue }
            total += summary.usage.cost.usd
            isComplete = isComplete && summary.usage.cost.isComplete
            priced += 1
        }
        guard priced > 0 else { return "" }
        return String.localizedStringWithFormat(
            String(localized: "trace.run.apiEquivalent", defaultValue: "%@ API eq.", bundle: .module),
            TraceFormat().usd(total) + (isComplete ? "" : "*")
        )
    }

    /// Opens a run: its terminals while it runs, its activity once it ended.
    private func openRun(_ run: WorkflowRunState) {
        model.runTab = run.status == .running || run.status == .pausedNeedsInput ? .live : .activity
        model.selectedRunID = run.runID
    }

    /// Starts a run and follows it.
    private func start(_ workflowID: String, in folder: String) {
        Task {
            guard let runID = await workflows.run(workflowID, in: folder) else { return }
            model.selectedWorkflowID = workflowID
            model.workflowMode = .runs
            model.runTab = .live
            model.selectedRunID = runID
        }
    }

    private func runToolbarActions(_ run: WorkflowRunState) -> WorkflowRunToolbar.Actions {
        WorkflowRunToolbar.Actions(
            stop: { Task { await workflows.stopRun(run.runID) } },
            resume: { Task { await workflows.resume(run.runID) } },
            rerun: { Task { await workflows.rerun(run.runID) } },
            showDefinition: {
                model.selectedRunID = nil
                model.workflowMode = .definition
            },
            delete: {
                Task {
                    await workflows.deleteRun(run.runID)
                    model.selectedRunID = nil
                }
            }
        )
    }

    /// The canvas with the inspector beside it once a node is selected; below
    /// ``inspectorBreakpoint`` the inspector replaces the canvas and offers Back.
    private func content(_ workflow: Workflow) -> some View {
        GeometryReader { proxy in
            let isNarrow = proxy.size.width < Self.inspectorBreakpoint
            HStack(spacing: 0) {
                if !(isNarrow && (selection != nil || agentPanel != nil)) {
                    canvas(workflow)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if selection != nil || agentPanel != nil {
                    if !isNarrow {
                        Rectangle().fill(Color.traceSeparator).frame(width: 1)
                    }
                    inspector(workflow, isNarrow: isNarrow)
                        .frame(width: isNarrow ? proxy.size.width : Self.inspectorWidth)
                        .frame(maxHeight: .infinity)
                        .background(Color.traceSurface)
                        .environment(\.inspectorAgents, agentContext(workflow))
                }
            }
        }
    }

    @ViewBuilder
    private func canvas(_ workflow: Workflow) -> some View {
        switch model.workflowMode {
        case .definition:
            WorkflowCanvas(
                workflow: workflow,
                run: nil,
                selection: $selection,
                insert: { kind, index in
                    let block = WorkflowBlockTemplate().block(kind, now: Date()) { Double.random(in: 0..<1) }
                    workflows.edit(workflow.id) { $0.insert(block, at: index) }
                    selection = .block(block.id)
                },
                addWorker: { parallelID in
                    workflows.edit(workflow.id) { edited in
                        guard case var .parallel(parallel)? = edited.block(withID: parallelID) else { return }
                        let worker = WorkflowBlockTemplate().worker(
                            named: String.localizedStringWithFormat(
                                String(localized: "trace.workflow.workerName", defaultValue: "Worker %lld", bundle: .module),
                                Int64(parallel.workers.count + 1)
                            ),
                            now: Date(),
                            random: Double.random(in: 0..<1)
                        )
                        parallel.workers.append(worker)
                        edited.update(.parallel(parallel))
                    }
                },
                cameras: cameras
            )
            .overlay(alignment: .bottom) {
                if let deletion = undoDeletion, deletion.workflowID == workflow.id {
                    WorkflowUndoBanner(name: deletion.block.name) {
                        workflows.edit(deletion.workflowID) { $0.insert(deletion.block, at: deletion.index) }
                        selection = .block(deletion.block.id)
                        undoDeletion = nil
                    }
                    .padding(.bottom, 16)
                    .task(id: deletion.block.id) {
                        try? await Task.sleep(for: WorkflowUndoBanner.displayDuration)
                        if undoDeletion?.block.id == deletion.block.id { undoDeletion = nil }
                    }
                }
            }
        case .runs:
            if let run = shownRun(of: workflow.id) {
                WorkflowCanvas(
                    workflow: run.workflowSnapshot,
                    run: run,
                    selection: $selection,
                    insert: nil,
                    addWorker: nil,
                    cameras: cameras
                )
            } else {
                Text(String(localized: "trace.workflow.noRuns", defaultValue: "This workflow has not run yet.", bundle: .module))
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WorkflowCanvasGrid())
            }
        }
    }

    /// The inspector: an agent's editor or the roster when open, else the selected node's fields
    /// (definition) or live detail (run); with a way back to the canvas.
    @ViewBuilder
    private func inspector(_ workflow: Workflow, isNarrow: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if isNarrow {
                    Button {
                        closeInspector()
                    } label: {
                        Label(String(localized: "trace.inspector.backToCanvas", defaultValue: "Canvas", bundle: .module), systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                }
                Spacer(minLength: 0)
                if !isNarrow {
                    TraceIconButton(
                        systemImage: "xmark",
                        help: String(localized: "trace.inspector.close", defaultValue: "Close inspector", bundle: .module),
                        action: closeInspector
                    )
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            switch agentPanel {
            case .roster?:
                WorkflowAgentRoster(agents: workflow.agents, codexModels: codexModels, open: { id in
                    agentPanel = .agent(id: id, returnTo: nil)
                }, add: {
                    let name = String.localizedStringWithFormat(
                        String(localized: "trace.agent.newName", defaultValue: "Agent %lld", bundle: .module),
                        Int64(workflow.agents.count + 1)
                    )
                    if let id = addAgent(to: workflow.id, named: name) { agentPanel = .agent(id: id, returnTo: nil) }
                })
            case let .agent(id, returnTo)?:
                if let agent = workflow.agent(withID: id) {
                    WorkflowAgentEditor(
                        agent: agent,
                        codexModels: codexModels,
                        usage: workflow.blocks.filter { $0.agentIDs.contains(id) }.map { ($0.id, $0.name) },
                        isJudge: workflow.judgeAgentID == id,
                        backTitle: returnTo.flatMap { workflow.block(withID: $0.blockID)?.name }
                            ?? String(localized: "trace.agent.roster", defaultValue: "Agents", bundle: .module),
                        actions: agentEditorActions(workflow.id, agentID: id, returnTo: returnTo)
                    )
                    .id(id)
                }
            case nil:
                if let selection {
                    switch model.workflowMode {
                    case .definition:
                        WorkflowBlockInspector(workflow: workflow, selection: selection, actions: inspectorActions(workflow))
                    case .runs:
                        if let run = shownRun(of: workflow.id) {
                            WorkflowRunBlockDetail(run: run, selection: selection, actions: runDetailActions(run))
                        }
                    }
                }
            }
        }
        .onExitCommand(perform: closeInspector)
    }

    private func closeInspector() {
        selection = nil
        agentPanel = nil
    }

    /// Adds a Claude agent to the workflow and returns its id.
    private func addAgent(to workflowID: String, named name: String) -> String? {
        let agent = WorkflowBlockTemplate().agent(named: name, provider: .claude, now: Date(), random: Double.random(in: 0..<1))
        workflows.edit(workflowID) { $0.updateAgent(agent) }
        return agent.id
    }

    /// What step inspectors need to choose and edit agents.
    private func agentContext(_ workflow: Workflow) -> InspectorAgentContext {
        InspectorAgentContext(
            agents: workflow.agents,
            codexModels: codexModels,
            newAgent: { name in addAgent(to: workflow.id, named: name) },
            editAgent: { id in agentPanel = .agent(id: id, returnTo: selection) }
        )
    }

    private func agentEditorActions(_ workflowID: String, agentID: String, returnTo: WorkflowSelection?) -> WorkflowAgentEditor.Actions {
        WorkflowAgentEditor.Actions(
            update: { agent in workflows.edit(workflowID) { $0.updateAgent(agent) } },
            setJudge: { isJudge in
                workflows.edit(workflowID) { edited in
                    if isJudge {
                        edited.judgeAgentID = agentID
                    } else if edited.judgeAgentID == agentID {
                        edited.judgeAgentID = nil
                    }
                }
            },
            delete: {
                workflows.edit(workflowID) { $0.removeAgent(agentID) }
                agentPanel = .roster
            },
            back: { agentPanel = returnTo == nil ? .roster : nil },
            showStep: { stepID in
                agentPanel = nil
                selection = .block(stepID)
            }
        )
    }

    /// The run the Runs mode shows: the chosen one, else the newest.
    private func shownRun(of workflowID: String) -> WorkflowRunState? {
        let runs = workflows.runs(of: workflowID)
        return model.selectedRunID.flatMap { id in runs.first { $0.runID == id } } ?? runs.first
    }

    private var modeBinding: Binding<WorkflowPageMode> {
        Binding { model.workflowMode } set: { model.workflowMode = $0 }
    }

    private func toolbarActions(_ id: String) -> WorkflowToolbar.Actions {
        WorkflowToolbar.Actions(
            rename: { name in workflows.edit(id) { $0.name = name } },
            updateTriggers: { triggers in workflows.edit(id) { $0.triggers = triggers } },
            save: { Task { await workflows.save(id) } },
            run: {
                if let folder = workflows.folder(for: id) {
                    start(id, in: folder)
                } else {
                    isChoosingFolder = true
                }
            },
            chooseFolder: { isChoosingFolder = true },
            showAgents: {
                if model.workflowMode != .definition { model.workflowMode = .definition }
                agentPanel = agentPanel == .roster ? nil : .roster
            },
            duplicate: {
                Task {
                    let name = String.localizedStringWithFormat(
                        String(localized: "trace.workflow.copyName", defaultValue: "%@ copy", bundle: .module),
                        workflows.workflow(id)?.name ?? ""
                    )
                    guard let copy = await workflows.duplicate(id, named: name) else { return }
                    model.selectedWorkflowID = copy
                    model.workflowMode = .definition
                }
            },
            delete: {
                Task {
                    await workflows.delete(id)
                    model.selectedWorkflowID = workflows.workflows.first?.id
                }
            }
        )
    }

    /// The name a new workflow starts with.
    static var newWorkflowName: String {
        String(localized: "trace.workflow.newName", defaultValue: "New workflow", bundle: .module)
    }

    /// Removing a step keeps it for Undo until the banner goes away.
    private func inspectorActions(_ workflow: Workflow) -> WorkflowBlockInspector.Actions {
        let id = workflow.id
        return WorkflowBlockInspector.Actions(
            update: { block in workflows.edit(id) { $0.update(block) } },
            remove: { blockID in
                if let index = workflow.index(ofBlock: blockID) {
                    undoDeletion = WorkflowDeletedBlock(workflowID: id, block: workflow.blocks[index], index: index)
                }
                workflows.edit(id) { $0.removeBlock(blockID) }
            },
            move: { blockID, offset in workflows.edit(id) { $0.moveBlock(blockID, by: offset) } },
            select: { selection = $0 }
        )
    }

    private func runDetailActions(_ run: WorkflowRunState) -> WorkflowRunBlockDetail.Actions {
        WorkflowRunBlockDetail.Actions(
            reveal: { target in Task { await workflows.reveal(run.runID, blockID: target.blockID, slot: target.sessionSlot) } },
            approve: { blockID in Task { await workflows.approve(run.runID, blockID: blockID) } },
            fillInput: { block in pendingInput = WorkflowPendingInput(runID: run.runID, block: block) }
        )
    }
}
