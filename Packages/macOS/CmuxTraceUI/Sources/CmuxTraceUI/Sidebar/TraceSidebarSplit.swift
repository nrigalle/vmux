import CoreGraphics

/// How the Terminals page shares its height between Workspaces and History, in points.
///
/// Workspaces keeps its header and one row, History its controls and a few rows; when the sidebar
/// is too short for both, Workspaces gives way first, down to its header. Without a height the
/// person chose, Workspaces fits its rows up to three.
struct TraceSidebarSplit {
    static let workspacesMinimum: CGFloat = 80
    static let historyMinimum: CGFloat = 240
    /// Below this split height, Workspaces may shrink to its header.
    static let compactHeight: CGFloat = 328
    /// Workspace rows the default split shows before the pane scrolls.
    static let defaultVisibleWorkspaces = 3

    /// The page's height, the divider's included.
    let totalHeight: CGFloat

    /// Heights the Workspaces pane may take.
    var workspacesRange: ClosedRange<CGFloat> {
        let available = totalHeight - TraceMetrics.splitDividerHeight
        let lower = available < Self.compactHeight ? TraceMetrics.sectionHeaderHeight : Self.workspacesMinimum
        return lower...max(lower, available - Self.historyMinimum)
    }

    /// The Workspaces pane's height: the person's choice, else the default for `rows` workspaces,
    /// kept within ``workspacesRange``.
    func workspacesHeight(preferred: CGFloat?, rows: Int) -> CGFloat {
        let range = workspacesRange
        let wanted = preferred ?? TraceMetrics.sectionHeaderHeight + CGFloat(min(max(rows, 1), Self.defaultVisibleWorkspaces)) * TraceMetrics.workspaceRowHeight
        return min(max(wanted, range.lowerBound), range.upperBound)
    }
}
