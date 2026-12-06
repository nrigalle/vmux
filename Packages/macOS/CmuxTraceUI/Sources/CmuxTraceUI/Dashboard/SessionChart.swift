import CmuxTrace
import SwiftUI

/// A dashboard chart: a series over time, its latest value as the headline, and an optional ceiling.
struct SessionChart: Equatable {
    let title: String
    /// Latest value, formatted.
    let headline: String
    let points: [SessionDetailPoint]
    let tint: Color
    /// Value drawn as a dashed line, such as the context window size; nil for none.
    let ceiling: Double?
    /// Formats axis values.
    let axisLabel: (Double) -> String

    static func == (lhs: SessionChart, rhs: SessionChart) -> Bool {
        lhs.title == rhs.title && lhs.headline == rhs.headline && lhs.points == rhs.points && lhs.ceiling == rhs.ceiling
    }
}
