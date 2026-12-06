import CoreGraphics

/// Sizes of the validated sidebar design, in points.
struct TraceMetrics {
    /// Corner radius of rows, controls and buttons.
    static let controlRadius: CGFloat = 6
    /// Corner radius of large surfaces.
    static let surfaceRadius: CGFloat = 12
    /// Height of popup buttons, toggles, the search field and buttons.
    static let controlHeight: CGFloat = 28
    /// Square hover buttons on rows.
    static let rowButtonSize: CGFloat = 24
    /// Workspace row height.
    static let workspaceRowHeight: CGFloat = 48
    /// History row height.
    static let historyRowHeight: CGFloat = 72
    /// Horizontal inset of rows from the sidebar edges.
    static let rowInset: CGFloat = 8
    /// Horizontal inset of controls from the sidebar edges.
    static let controlInset: CGFloat = 12
    /// Leading inset of section headers.
    static let headerLeading: CGFloat = 20
    /// Height of a pane's section header.
    static let sectionHeaderHeight: CGFloat = 32
    /// Height of the band between the Workspaces and History panes.
    static let splitDividerHeight: CGFloat = 8
}
