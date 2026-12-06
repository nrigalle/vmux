import Charts
import CmuxFoundation
import SwiftUI

/// A chart card of fixed height: title (or a switch between charts) and latest value, then the
/// series as a filled line.
struct SessionChartCard<Title: View>: View {
    let chart: SessionChart
    @ViewBuilder let title: () -> Title

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                title()
                Spacer(minLength: 8)
                Text(chart.headline)
                    .cmuxFont(size: 13, weight: .semibold, monospacedDigit: true)
                    .foregroundStyle(Color.traceText)
            }
            if chart.points.count < 2 {
                Text(String(localized: "trace.dashboard.notEnoughData", defaultValue: "Not enough activity to chart yet.", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(Array(chart.points.enumerated()), id: \.offset) { _, point in
                        AreaMark(x: .value("Time", point.date), y: .value("Value", point.value))
                            .foregroundStyle(LinearGradient(colors: [chart.tint.opacity(0.28), chart.tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value("Value", point.value))
                            .foregroundStyle(chart.tint)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.monotone)
                    }
                    if let ceiling = chart.ceiling {
                        RuleMark(y: .value("Limit", ceiling))
                            .foregroundStyle(Color.traceMuted)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { value in
                        AxisGridLine().foregroundStyle(Color.traceSeparator)
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(chart.axisLabel(number)).cmuxFont(size: 10).foregroundStyle(Color.traceTertiary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.traceSeparator.opacity(0.5))
                        AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Color.traceTertiary)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SessionDashboardLayout.chartHeight)
        .background(RoundedRectangle(cornerRadius: SessionDashboardLayout.cardRadius, style: .continuous).fill(Color.traceSurface))
    }
}

extension SessionChartCard where Title == SessionChartTitle {
    /// A card titled with the chart's own name.
    init(chart: SessionChart) {
        self.init(chart: chart) { SessionChartTitle(text: chart.title) }
    }
}

/// A chart card's plain title.
struct SessionChartTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceSecondary)
    }
}
