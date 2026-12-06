import Foundation

/// A workflow in the sidebar: its row, and the runs listed under it when expanded.
struct WorkflowRowValue: Identifiable, Equatable, Sendable {
    /// A run listed under its workflow.
    struct Run: Identifiable, Equatable, Sendable {
        let id: String
        let state: WorkflowGlyphState
        /// `Today 10:12 · Needs you`.
        let line: String
        let isSelected: Bool
    }

    let id: String
    let name: String
    /// Runs needing a person.
    let attentionCount: Int
    let isSelected: Bool
    /// Active runs, then the latest finished ones.
    let runs: [Run]
    /// Whether older runs exist beyond those listed.
    let hasMoreRuns: Bool
}
