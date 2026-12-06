public import Foundation

/// One point of a dashboard chart.
public struct SessionDetailPoint: Sendable, Hashable {
    /// When the value was recorded.
    public let date: Date
    /// Tokens or US dollars, depending on the chart.
    public let value: Double

    /// Creates a point.
    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}
