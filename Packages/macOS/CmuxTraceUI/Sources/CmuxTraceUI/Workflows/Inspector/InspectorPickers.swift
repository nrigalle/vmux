import CmuxTrace
import SwiftUI

/// The Claude model of a step: the curated models, plus the saved one when it is not listed.
struct InspectorModelPicker: View {
    @Binding var model: ModelChoice

    var body: some View {
        let choices = ModelChoice.curated.contains(model) ? ModelChoice.curated : ModelChoice.curated + [model]
        Picker("", selection: $model) {
            ForEach(choices, id: \.self) { choice in
                Text(name(of: choice)).tag(choice)
            }
        }
        .labelsHidden()
    }

    private func name(of choice: ModelChoice) -> String {
        if choice.isAccountDefault {
            return String(localized: "trace.newSession.accountDefault", defaultValue: "Account default", bundle: .module)
        }
        return AgentModelOption.claudeModels.first { $0.modelID == choice.rawValue }?.displayName ?? choice.rawValue
    }
}

/// The reasoning effort of a step.
struct InspectorEffortPicker: View {
    @Binding var effort: EffortLevel

    var body: some View {
        Picker("", selection: $effort) {
            ForEach(EffortLevel.allCases.filter { $0.isSupported(by: .claude) || $0 == effort }, id: \.self) { level in
                Text(title(level)).tag(level)
            }
        }
        .labelsHidden()
    }

    private func title(_ level: EffortLevel) -> String {
        switch level {
        case .low: return String(localized: "trace.effort.low", defaultValue: "Low", bundle: .module)
        case .medium: return String(localized: "trace.effort.medium", defaultValue: "Medium", bundle: .module)
        case .high: return String(localized: "trace.effort.high", defaultValue: "High", bundle: .module)
        case .xhigh: return String(localized: "trace.effort.xhigh", defaultValue: "Extra high", bundle: .module)
        case .max: return String(localized: "trace.effort.max", defaultValue: "Max", bundle: .module)
        case .ultra: return String(localized: "trace.effort.ultra", defaultValue: "Ultra", bundle: .module)
        }
    }
}

/// Another block of the workflow, or none.
struct InspectorBlockPicker: View {
    @Binding var blockID: String?
    /// Blocks that may be chosen, in order.
    let candidates: [WorkflowBlock]
    /// What choosing none means, such as "End of the workflow".
    let noneTitle: String

    var body: some View {
        Picker("", selection: $blockID) {
            Text(noneTitle).tag(String?.none)
            ForEach(candidates, id: \.id) { block in
                Text(block.name).tag(String?.some(block.id))
            }
        }
        .labelsHidden()
    }
}

/// An optional variable name: empty means no variable.
struct InspectorVariableField: View {
    @Binding var name: String?
    var prompt = "result"

    var body: some View {
        TextField("", text: Binding { name ?? "" } set: { name = $0.isEmpty ? nil : $0 }, prompt: Text(verbatim: prompt))
            .textFieldStyle(.roundedBorder)
            .cmuxFont(size: 12, design: .monospaced)
    }
}
