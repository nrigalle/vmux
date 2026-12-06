import CmuxTrace

/// A group of the insertion picker: what its steps are about, and which kinds it offers.
struct WorkflowInsertionGroup: Identifiable {
    let id: String
    let title: String
    let kinds: [WorkflowBlockKind]

    /// The picker's groups, in order.
    static var all: [WorkflowInsertionGroup] {
        [
            WorkflowInsertionGroup(
                id: "agents",
                title: String(localized: "trace.library.agents", defaultValue: "Agents", bundle: .module),
                kinds: [.worker, .message, .parallel, .pool, .map, .llm]
            ),
            WorkflowInsertionGroup(
                id: "flow",
                title: String(localized: "trace.library.flow", defaultValue: "Flow", bundle: .module),
                kinds: [.evaluator, .loop, .condition, .wait, .reduce]
            ),
            WorkflowInsertionGroup(
                id: "people",
                title: String(localized: "trace.library.people", defaultValue: "People", bundle: .module),
                kinds: [.approval, .input]
            ),
            WorkflowInsertionGroup(
                id: "actions",
                title: String(localized: "trace.library.actions", defaultValue: "Actions", bundle: .module),
                kinds: [.script, .http, .file]
            ),
        ]
    }
}
