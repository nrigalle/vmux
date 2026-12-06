import CoreGraphics

/// Sizes of the workflow canvas, in points at 100 % zoom.
struct WorkflowCanvasMetrics {
    /// Block nodes.
    static let nodeDiameter: CGFloat = 48
    /// Start and End nodes.
    static let endpointDiameter: CGFloat = 40
    /// The orchestrator beside judged blocks.
    static let orchestratorDiameter: CGFloat = 30
    /// Width reserved for a node's name and state line.
    static let labelWidth: CGFloat = 170
    /// A parallel worker's column, node and label.
    static let workerColumnWidth: CGFloat = 132
    /// Height of the lines that join a parallel split to its workers and its workers to the merger.
    static let branchHeight: CGFloat = 26
    /// Dashed loop and skip arrows run this far beside the flow.
    static let arrowOffset: CGFloat = 70
    /// Distance between the background's dots.
    static let gridSpacing: CGFloat = 22
}
