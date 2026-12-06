import CmuxTrace
import SwiftUI

/// What a step inspector needs to choose and edit agents, handed down through the environment so
/// every block inspector reads it without taking it as a parameter.
struct InspectorAgentContext {
    /// The workflow's agents, in roster order.
    var agents: [WorkflowAgent] = []
    /// Codex models from the installed CLI, empty until read.
    var codexModels: [AgentModelOption] = []
    /// Adds an agent named after the step and returns its id.
    var newAgent: (_ suggestedName: String) -> String? = { _ in nil }
    /// Opens an agent's editor, with Back returning to the step.
    var editAgent: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    /// The agents a step inspector can choose from.
    @Entry var inspectorAgents = InspectorAgentContext()
}
