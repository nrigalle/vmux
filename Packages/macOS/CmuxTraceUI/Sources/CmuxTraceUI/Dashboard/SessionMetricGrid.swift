import CmuxFoundation
import SwiftUI

/// The dashboard's summary figures on equal tracks: six across, or three or two per row.
struct SessionMetricGrid: View {
    let metrics: [SessionMetric]
    let columns: Int

    var body: some View {
        Grid(horizontalSpacing: SessionDashboardLayout.gutter, verticalSpacing: SessionDashboardLayout.gutter) {
            ForEach(Array(stride(from: 0, to: metrics.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(metrics[start..<min(start + columns, metrics.count)]) { metric in
                        cell(metric)
                    }
                }
            }
        }
    }

    private func cell(_ metric: SessionMetric) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(metric.label)
                    .lineLimit(1)
            } icon: {
                Image(systemName: metric.systemImage)
                    .foregroundStyle(Color.traceTertiary)
            }
            .labelStyle(.titleAndIcon)
            .cmuxFont(size: 12)
            .foregroundStyle(Color.traceSecondary)
            Text(metric.value)
                .cmuxFont(size: 20, weight: .semibold, monospacedDigit: true)
                .foregroundStyle(Color.traceText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(metric.note.isEmpty ? " " : metric.note)
                .cmuxFont(size: 11)
                .foregroundStyle(metric.noteTint)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: SessionDashboardLayout.metricHeight, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: SessionDashboardLayout.cardRadius, style: .continuous).fill(Color.traceSurface))
        .accessibilityElement(children: .combine)
    }
}
