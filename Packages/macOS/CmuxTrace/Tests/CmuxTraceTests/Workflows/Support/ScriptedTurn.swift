@testable import CmuxTrace

/// How a scripted session's turn ends and what Claude answered in it.
struct ScriptedTurn: Sendable {
    let end: WorkflowTurnEnd
    let answer: String

    /// A finished turn answering `text`.
    static func answer(_ text: String) -> ScriptedTurn {
        ScriptedTurn(end: .stopped, answer: text)
    }

    /// A turn that ended another way, without an answer.
    static func ended(_ end: WorkflowTurnEnd) -> ScriptedTurn {
        ScriptedTurn(end: end, answer: "")
    }
}
