import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The Workflows page's toolbar, the same in Definition and Runs: the workflow's name and a summary
/// of the mode on the left, Definition | Runs at the exact center, and the workflow's actions on the
/// right. Nothing in it moves when the mode changes; below 1080 pt, Agents, Triggers and Save fold
/// into More.
struct WorkflowToolbar: View {
    /// What the toolbar's buttons do.
    struct Actions {
        let rename: (String) -> Void
        let updateTriggers: ([WorkflowTrigger]) -> Void
        let save: () -> Void
        let run: () -> Void
        let chooseFolder: () -> Void
        let showAgents: () -> Void
        let duplicate: () -> Void
        let delete: () -> Void
    }

    /// Width below which Agents, Triggers and Save move into More.
    private static let compactWidth: CGFloat = 1080

    let workflow: Workflow
    @Binding var mode: WorkflowPageMode
    /// Every run of the workflow, newest first.
    let runs: [WorkflowRunState]
    let hasChanges: Bool
    let actions: Actions

    @State private var isConfirmingDelete = false
    @State private var isEditingTriggers = false

    var body: some View {
        let problems = WorkflowValidator().errors(in: workflow)
        GeometryReader { proxy in
            let isCompact = proxy.size.width < Self.compactWidth
            WorkflowToolbarLayout {
                title(problems: problems)
                Picker("", selection: $mode) {
                    Text(String(localized: "trace.workflow.definition", defaultValue: "Definition", bundle: .module)).tag(WorkflowPageMode.definition)
                    Text(String(localized: "trace.workflow.runs", defaultValue: "Runs", bundle: .module)).tag(WorkflowPageMode.runs)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 176)
                actionsGroup(problems: problems, isCompact: isCompact)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .confirmationDialog(
            String.localizedStringWithFormat(String(localized: "trace.workflow.deleteTitle", defaultValue: "Delete %@?", bundle: .module), workflow.name),
            isPresented: $isConfirmingDelete
        ) {
            Button(String(localized: "trace.workflow.delete", defaultValue: "Delete workflow", bundle: .module), role: .destructive, action: actions.delete)
        } message: {
            Text(String(localized: "trace.workflow.deleteMessage", defaultValue: "Its past runs stay in Runs.", bundle: .module))
        }
    }

    private func title(problems: [WorkflowValidationError]) -> some View {
        let showsProblems = mode == .definition && !problems.isEmpty
        return VStack(alignment: .leading, spacing: 2) {
            TextField("", text: Binding { workflow.name } set: { actions.rename($0) })
                .textFieldStyle(.plain)
                .cmuxFont(size: 15, weight: .semibold)
                .foregroundStyle(Color.traceText)
            Text(subtitle(problems: problems))
                .cmuxFont(size: 12)
                .foregroundStyle(showsProblems ? Color.traceAttention : Color.traceSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: 280, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionsGroup(problems: [WorkflowValidationError], isCompact: Bool) -> some View {
        HStack(spacing: 8) {
            if !isCompact {
                Button(action: actions.showAgents) {
                    counted(String(localized: "trace.agent.roster", defaultValue: "Agents", bundle: .module), workflow.agents.count)
                }
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                .frame(minWidth: 88)
                Button {
                    isEditingTriggers.toggle()
                } label: {
                    counted(String(localized: "trace.workflow.triggers", defaultValue: "Triggers", bundle: .module), workflow.triggers.filter(\.isEnabled).count)
                }
                .buttonStyle(TraceButtonStyle(kind: .secondary))
                .frame(minWidth: 88)
                .popover(isPresented: $isEditingTriggers, arrowEdge: .bottom) {
                    WorkflowTriggersEditor(triggers: workflow.triggers, update: actions.updateTriggers)
                }
                Button(String(localized: "trace.workflow.save", defaultValue: "Save", bundle: .module), action: actions.save)
                    .buttonStyle(TraceButtonStyle(kind: .secondary))
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!hasChanges)
            }
            moreMenu(isCompact: isCompact)
            Button(action: actions.run) {
                Label(String(localized: "trace.workflow.run", defaultValue: "Run workflow", bundle: .module), systemImage: "play.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(TraceButtonStyle(kind: .primary))
            .disabled(!problems.isEmpty || runs.contains { $0.status == .running || $0.status == .pausedNeedsInput })
            .help(problems.first?.message ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func counted(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if count > 0 {
                Text(count, format: .number).foregroundStyle(Color.traceSecondary)
            }
        }
    }

    private func moreMenu(isCompact: Bool) -> some View {
        Menu {
            if isCompact {
                Button(String(localized: "trace.agent.roster", defaultValue: "Agents", bundle: .module), action: actions.showAgents)
                Button(String(localized: "trace.workflow.triggers", defaultValue: "Triggers", bundle: .module)) { isEditingTriggers = true }
                Button(String(localized: "trace.workflow.save", defaultValue: "Save", bundle: .module), action: actions.save)
                    .disabled(!hasChanges)
                Divider()
            }
            Button(String(localized: "trace.workflow.changeFolder", defaultValue: "Choose run folder…", bundle: .module), action: actions.chooseFolder)
            Button(String(localized: "trace.workflow.duplicate", defaultValue: "Duplicate", bundle: .module), action: actions.duplicate)
            Divider()
            Button(String(localized: "trace.workflow.delete", defaultValue: "Delete workflow", bundle: .module), role: .destructive) {
                isConfirmingDelete = true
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
        .help(String(localized: "trace.workflow.more", defaultValue: "More", bundle: .module))
        .popover(isPresented: Binding { isCompact && isEditingTriggers } set: { isEditingTriggers = $0 }, arrowEdge: .bottom) {
            WorkflowTriggersEditor(triggers: workflow.triggers, update: actions.updateTriggers)
        }
    }

    /// Definition: blocks and agents, or what to fix, and unsaved changes. Runs: how many runs, how
    /// many are active, and how many wait on the person.
    private func subtitle(problems: [WorkflowValidationError]) -> String {
        switch mode {
        case .definition:
            if !problems.isEmpty {
                return String.localizedStringWithFormat(
                    String(localized: "trace.workflow.problems", defaultValue: "%lld problems to fix before running", bundle: .module),
                    Int64(problems.count)
                )
            }
            var parts = [
                String.localizedStringWithFormat(String(localized: "trace.workflow.blockCount", defaultValue: "%lld blocks", bundle: .module), Int64(workflow.blocks.count)),
                String.localizedStringWithFormat(String(localized: "trace.workflow.agentCount", defaultValue: "%lld agents", bundle: .module), Int64(workflow.agents.count)),
            ]
            if hasChanges {
                parts.append(String(localized: "trace.workflow.unsaved", defaultValue: "Not saved", bundle: .module))
            }
            return parts.joined(separator: " · ")
        case .runs:
            let active = runs.filter { $0.status == .running || $0.status == .pausedNeedsInput }
            var parts = [String.localizedStringWithFormat(String(localized: "trace.workflow.runCount", defaultValue: "%lld runs", bundle: .module), Int64(runs.count))]
            if !active.isEmpty {
                parts.append(String.localizedStringWithFormat(String(localized: "trace.workflow.activeCount", defaultValue: "%lld active", bundle: .module), Int64(active.count)))
            }
            let waiting = active.filter(\.needsAttention).count
            if waiting > 0 {
                parts.append(String.localizedStringWithFormat(String(localized: "trace.workflow.waitingCount", defaultValue: "%lld need you", bundle: .module), Int64(waiting)))
            }
            return parts.joined(separator: " · ")
        }
    }
}
