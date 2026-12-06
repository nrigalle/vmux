import CmuxFoundation
import CmuxTrace
import SwiftUI

/// Edits one agent in the inspector: name, provider, model, effort and permissions, then the steps
/// that use it. Changes apply to every one of those steps; runs already started keep what they had.
///
/// Switching provider keeps what each provider had, so switching back restores it; a model or effort
/// the new provider lacks becomes its default, and the editor says so.
struct WorkflowAgentEditor: View {
    /// What the editor changes.
    struct Actions {
        let update: (WorkflowAgent) -> Void
        let setJudge: (Bool) -> Void
        let delete: () -> Void
        let back: () -> Void
        let showStep: (String) -> Void
    }

    let agent: WorkflowAgent
    let codexModels: [AgentModelOption]
    /// Steps that use the agent, in workflow order.
    let usage: [(id: String, name: String)]
    let isJudge: Bool
    /// Where Back returns: the roster, or the step the editor was opened from.
    let backTitle: String
    let actions: Actions

    @State private var remembered: [SessionProvider: WorkflowAgent] = [:]
    @State private var replacedEffort: EffortLevel?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: actions.back) {
                Label(backTitle, systemImage: "chevron.left")
                    .labelStyle(.titleAndIcon)
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceAccentText)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 32, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field(String(localized: "trace.agent.name", defaultValue: "Name", bundle: .module)) {
                        TextField("", text: Binding { agent.name } set: { name in
                            var copy = agent
                            copy.name = name
                            actions.update(copy)
                        })
                        .textFieldStyle(.roundedBorder)
                    }
                    field(String(localized: "trace.agent.provider", defaultValue: "Provider", bundle: .module)) {
                        Picker("", selection: Binding(get: { agent.provider }, set: switchProvider)) {
                            Text(SessionProvider.claude.displayName).tag(SessionProvider.claude)
                            Text(SessionProvider.codex.displayName).tag(SessionProvider.codex)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    field(String(localized: "trace.agent.model", defaultValue: "Model", bundle: .module)) {
                        modelPicker
                    }
                    field(String(localized: "trace.agent.effort", defaultValue: "Effort", bundle: .module)) {
                        effortPicker
                        if let replacedEffort {
                            Text(String.localizedStringWithFormat(
                                String(localized: "trace.agent.effortReplaced", defaultValue: "%1$@ has no %2$@ effort: Medium is used.", bundle: .module),
                                agent.provider.displayName,
                                replacedEffort.rawValue
                            ))
                            .cmuxFont(size: 11)
                            .foregroundStyle(Color.traceAttention)
                        }
                    }
                    field(String(localized: "trace.agent.permissions", defaultValue: "Permissions", bundle: .module)) {
                        permissionPicker
                    }
                    Toggle(isOn: Binding(get: { isJudge }, set: { actions.setJudge($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "trace.agent.isJudge", defaultValue: "Judge the steps", bundle: .module))
                                .cmuxFont(size: 13)
                                .foregroundStyle(Color.traceText)
                            Text(String(localized: "trace.agent.isJudgeHint", defaultValue: "Checks whether each task is finished after every turn.", bundle: .module))
                                .cmuxFont(size: 11)
                                .foregroundStyle(Color.traceSecondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    usageSection
                    Button(String(localized: "trace.agent.delete", defaultValue: "Delete agent", bundle: .module), role: .destructive, action: actions.delete)
                        .buttonStyle(.plain)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceError)
                        .disabled(!usage.isEmpty)
                        .help(usage.isEmpty ? "" : String(localized: "trace.agent.deleteInUse", defaultValue: "Steps still use this agent.", bundle: .module))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    private var modelOptions: [AgentModelOption] {
        agent.provider == .claude ? AgentModelOption.claudeModels : codexModels
    }

    private var modelPicker: some View {
        let options = modelOptions
        let isKnown = agent.model.isAccountDefault || options.contains { $0.modelID == agent.model.rawValue }
        return VStack(alignment: .leading, spacing: 4) {
            Picker("", selection: Binding { agent.model } set: { model in
                var copy = agent
                copy.model = model
                if !supportedEfforts(for: model).contains(copy.effort) { copy.effort = .medium }
                actions.update(copy)
            }) {
                ForEach(options) { option in
                    Text(option.displayName ?? String(localized: "trace.agent.defaultModel", defaultValue: "Default", bundle: .module))
                        .tag(option.modelID.flatMap(ModelChoice.init(rawValue:)) ?? .accountDefault)
                }
                if !isKnown {
                    Text(agent.model.rawValue).tag(agent.model)
                }
            }
            .labelsHidden()
            if !isKnown {
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.agent.unknownModel", defaultValue: "%@ does not list this model.", bundle: .module),
                    agent.provider.displayName
                ))
                .cmuxFont(size: 11)
                .foregroundStyle(Color.traceAttention)
            }
        }
    }

    private var effortPicker: some View {
        Picker("", selection: Binding { agent.effort } set: { effort in
            var copy = agent
            copy.effort = effort
            replacedEffort = nil
            actions.update(copy)
        }) {
            ForEach(supportedEfforts(for: agent.model), id: \.self) { effort in
                Text(effortName(effort)).tag(effort)
            }
        }
        .labelsHidden()
    }

    private var permissionPicker: some View {
        let modes: [ClaudePermissionMode] = agent.provider == .claude
            ? [.bypassPermissions, .acceptEdits, .default, .plan]
            : [.bypassPermissions, .default, .plan]
        return Picker("", selection: Binding { agent.permissionMode ?? .bypassPermissions } set: { mode in
            var copy = agent
            copy.permissionMode = mode == .bypassPermissions ? nil : mode
            actions.update(copy)
        }) {
            ForEach(modes, id: \.self) { mode in
                Text(permissionName(mode)).tag(mode)
            }
        }
        .labelsHidden()
    }

    @ViewBuilder
    private var usageSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(usage.isEmpty
                ? String(localized: "trace.agent.unused", defaultValue: "No step uses this agent yet.", bundle: .module)
                : String.localizedStringWithFormat(String(localized: "trace.agent.usedBy", defaultValue: "Used by %lld steps", bundle: .module), Int64(usage.count)))
                .cmuxFont(size: 12, weight: .medium)
                .foregroundStyle(Color.traceSecondary)
            ForEach(usage, id: \.id) { step in
                Button {
                    actions.showStep(step.id)
                } label: {
                    Label(step.name, systemImage: "arrow.turn.down.right")
                        .labelStyle(.titleAndIcon)
                        .cmuxFont(size: 12)
                        .foregroundStyle(Color.traceAccentText)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Switches provider, keeping what each provider had for when the person switches back.
    private func switchProvider(_ provider: SessionProvider) {
        guard provider != agent.provider else { return }
        remembered[agent.provider] = agent
        var copy = agent
        copy.provider = provider
        if let previous = remembered[provider] {
            copy.model = previous.model
            copy.effort = previous.effort
            copy.permissionMode = previous.permissionMode
            replacedEffort = nil
        } else {
            copy.model = .accountDefault
            if !copy.effort.isSupported(by: provider) {
                replacedEffort = copy.effort
                copy.effort = .medium
            } else {
                replacedEffort = nil
            }
            if copy.permissionMode == .acceptEdits, provider == .codex { copy.permissionMode = nil }
        }
        actions.update(copy)
    }

    /// Efforts the model accepts, in order; every effort the provider supports when the model does not say.
    private func supportedEfforts(for model: ModelChoice) -> [EffortLevel] {
        let option = modelOptions.first { ($0.modelID.flatMap(ModelChoice.init(rawValue:)) ?? .accountDefault) == model }
        let listed = option?.efforts ?? []
        let efforts = EffortLevel.allCases.filter { $0.isSupported(by: agent.provider) && (listed.isEmpty || listed.contains($0.rawValue)) }
        return efforts.contains(agent.effort) ? efforts : efforts + [agent.effort]
    }

    private func effortName(_ effort: EffortLevel) -> String {
        switch effort {
        case .low: return String(localized: "trace.effort.low", defaultValue: "Low", bundle: .module)
        case .medium: return String(localized: "trace.effort.medium", defaultValue: "Medium", bundle: .module)
        case .high: return String(localized: "trace.effort.high", defaultValue: "High", bundle: .module)
        case .xhigh: return String(localized: "trace.effort.xhigh", defaultValue: "Extra high", bundle: .module)
        case .max: return String(localized: "trace.effort.max", defaultValue: "Max", bundle: .module)
        case .ultra: return String(localized: "trace.effort.ultra", defaultValue: "Ultra", bundle: .module)
        }
    }

    private func permissionName(_ mode: ClaudePermissionMode) -> String {
        switch mode {
        case .bypassPermissions: return String(localized: "trace.agent.permission.bypass", defaultValue: "Skip every prompt", bundle: .module)
        case .acceptEdits: return String(localized: "trace.agent.permission.acceptEdits", defaultValue: "Accept edits, ask for the rest", bundle: .module)
        case .default: return String(localized: "trace.agent.permission.ask", defaultValue: "Ask before acting", bundle: .module)
        case .plan: return String(localized: "trace.agent.permission.readOnly", defaultValue: "Read only", bundle: .module)
        case .auto, .dontAsk: return mode.rawValue
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .cmuxFont(size: 12, weight: .medium)
                .foregroundStyle(Color.traceSecondary)
            content()
        }
    }
}
