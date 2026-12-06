import CoreGraphics

/// How the dashboard arranges itself for the space it has, in points.
///
/// Every row shares the same tracks, so metrics, charts and the detail area line up at any width;
/// only the detail area scrolls, unless the window is too short to give it room.
struct SessionDashboardLayout: Equatable {
    /// Page margin.
    static let margin: CGFloat = 20
    /// Gap between cards and rows.
    static let gutter: CGFloat = 12
    /// Height of a metric card.
    static let metricHeight: CGFloat = 80
    /// Height of a chart card.
    static let chartHeight: CGFloat = 176
    /// Height of the collapsed Trends row.
    static let trendsHeight: CGFloat = 32
    /// Corner radius of cards.
    static let cardRadius: CGFloat = 10
    /// Shortest detail area before the whole page scrolls instead.
    static let minimumDetailHeight: CGFloat = 240

    /// Metric cards per row: six, three or two.
    let metricColumns: Int
    /// Whether both charts sit side by side; otherwise one chart switches between them.
    let chartsSideBySide: Bool
    /// Whether the charts start folded under a Trends row.
    let trendsFoldedByDefault: Bool

    /// The layout for a content size.
    init(size: CGSize) {
        switch size.width {
        case 1080...: metricColumns = 6
        case 720..<1080: metricColumns = 3
        default: metricColumns = 2
        }
        chartsSideBySide = size.width >= 720
        trendsFoldedByDefault = size.height < 720
    }

    /// Rows of metric cards for `count` metrics.
    func metricRows(_ count: Int) -> Int {
        (count + metricColumns - 1) / metricColumns
    }
}
