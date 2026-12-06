import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The labelled options of the New session sheet.
struct NewSessionOptionsGrid: View {
    @Binding var request: NewSessionRequest
    /// Models of the chosen agent, account default first.
    let models: [AgentModelOption]
    /// Whether the Codex list is still being read from the CLI.
    let isLoadingModels: Bool
    var isNameFocused: FocusState<Bool>.Binding

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label(String(localized: "trace.newSession.name", defaultValue: "Name", bundle: .module))
                TextField("", text: $request.name, prompt: Text(String(localized: "trace.newSession.namePrompt", defaultValue: "Optional", bundle: .module)))
                    .textFieldStyle(.roundedBorder)
                    .focused(isNameFocused)
            }
            GridRow {
                label(String(localized: "trace.newSession.model", defaultValue: "Model", bundle: .module))
                HStack(spacing: 8) {
                    Picker("", selection: modelBinding) {
                        ForEach(models) { option in
                            Text(option.displayName ?? String(localized: "trace.newSession.accountDefault", defaultValue: "Account default", bundle: .module))
                                .tag(option.modelID)
                        }
                    }
                    .labelsHidden()
                    if isLoadingModels {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            GridRow {
                label(String(localized: "trace.newSession.effort", defaultValue: "Effort", bundle: .module))
                Picker("", selection: $request.effort) {
                    Text(String(localized: "trace.newSession.effortDefault", defaultValue: "Default", bundle: .module)).tag(String?.none)
                    ForEach(efforts, id: \.self) { Text(effortTitle($0)).tag(String?.some($0)) }
                }
                .labelsHidden()
                .disabled(efforts.isEmpty)
            }
            GridRow {
                label(String(localized: "trace.newSession.permissions", defaultValue: "Permissions", bundle: .module))
                Picker("", selection: $request.permissionMode) {
                    ForEach(permissionModes, id: \.self) { Text(permissionTitle($0)).tag($0) }
                }
                .labelsHidden()
            }
            GridRow {
                label(String(localized: "trace.newSession.count", defaultValue: "Sessions", bundle: .module))
                Stepper(value: $request.count, in: 1...NewSessionRequest.maxSessionCount) {
                    Text(request.count, format: .number)
                        .cmuxFont(size: 12, monospacedDigit: true)
                }
                .help(String(localized: "trace.newSession.countHelp", defaultValue: "Several sessions open side by side, numbered after the name.", bundle: .module))
            }
        }
    }

    private var efforts: [String] {
        models.first { $0.modelID == request.model }?.efforts ?? []
    }

    /// Codex only tells its default apart from bypass; Claude has every mode.
    private var permissionModes: [ClaudePermissionMode] {
        request.provider == .claude ? ClaudePermissionMode.allCases : [.default, .bypassPermissions]
    }

    /// Picking a model drops an effort it does not accept.
    private var modelBinding: Binding<String?> {
        Binding {
            request.model
        } set: { model in
            request.model = model
            if let effort = request.effort, !(models.first { $0.modelID == model }?.efforts.contains(effort) ?? false) {
                request.effort = nil
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceSecondary)
            .gridColumnAlignment(.trailing)
    }

    private func effortTitle(_ effort: String) -> String {
        switch effort {
        case "low": return String(localized: "trace.effort.low", defaultValue: "Low", bundle: .module)
        case "medium": return String(localized: "trace.effort.medium", defaultValue: "Medium", bundle: .module)
        case "high": return String(localized: "trace.effort.high", defaultValue: "High", bundle: .module)
        case "xhigh": return String(localized: "trace.effort.xhigh", defaultValue: "Extra high", bundle: .module)
        case "max": return String(localized: "trace.effort.max", defaultValue: "Max", bundle: .module)
        case "ultra": return String(localized: "trace.effort.ultra", defaultValue: "Ultra", bundle: .module)
        default: return effort
        }
    }

    private func permissionTitle(_ mode: ClaudePermissionMode) -> String {
        switch mode {
        case .default where request.provider == .codex:
            return String(localized: "trace.permission.codexDefault", defaultValue: "Codex settings", bundle: .module)
        case .default: return String(localized: "trace.permission.default", defaultValue: "Ask before edits", bundle: .module)
        case .acceptEdits: return String(localized: "trace.permission.acceptEdits", defaultValue: "Accept edits automatically", bundle: .module)
        case .plan: return String(localized: "trace.permission.plan", defaultValue: "Plan mode", bundle: .module)
        case .auto: return String(localized: "trace.permission.auto", defaultValue: "Auto mode", bundle: .module)
        case .dontAsk: return String(localized: "trace.permission.dontAsk", defaultValue: "Pre-approved tools only", bundle: .module)
        case .bypassPermissions where request.provider == .codex:
            return String(localized: "trace.permission.codexBypass", defaultValue: "Bypass approvals and sandbox", bundle: .module)
        case .bypassPermissions: return String(localized: "trace.permission.bypass", defaultValue: "Bypass permissions", bundle: .module)
        }
    }
}
