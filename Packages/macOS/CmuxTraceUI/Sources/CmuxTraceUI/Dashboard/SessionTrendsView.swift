import CmuxFoundation
import SwiftUI

/// The dashboard's two charts: side by side on wide pages, one chart with a switch on narrow ones,
/// and folded under a Trends row on short ones until opened.
struct SessionTrendsView: View {
    /// Which chart the narrow layout shows.
    enum Shown: Hashable {
        case context, cost
    }

    let context: SessionChart
    let cost: SessionChart
    let layout: SessionDashboardLayout

    @State private var shown: Shown = .context
    @State private var isUnfolded: Bool?

    var body: some View {
        let isOpen = isUnfolded ?? !layout.trendsFoldedByDefault
        VStack(alignment: .leading, spacing: SessionDashboardLayout.gutter) {
            if layout.trendsFoldedByDefault {
                foldRow(isOpen: isOpen)
            }
            if isOpen {
                if layout.chartsSideBySide {
                    HStack(spacing: SessionDashboardLayout.gutter) {
                        SessionChartCard(chart: context)
                        SessionChartCard(chart: cost)
                    }
                } else {
                    SessionChartCard(chart: shown == .context ? context : cost) {
                        Picker("", selection: $shown) {
                            Text(context.title).tag(Shown.context)
                            Text(cost.title).tag(Shown.cost)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private func foldRow(isOpen: Bool) -> some View {
        Button {
            isUnfolded = !isOpen
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .cmuxFont(size: 10, weight: .semibold)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(Color.traceTertiary)
                Text(String(localized: "trace.dashboard.trends", defaultValue: "Trends", bundle: .module))
                    .cmuxFont(size: 12, weight: .medium)
                    .foregroundStyle(Color.traceSecondary)
                Spacer(minLength: 0)
            }
            .frame(height: SessionDashboardLayout.trendsHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen
            ? String(localized: "trace.dashboard.trendsShown", defaultValue: "Shown", bundle: .module)
            : String(localized: "trace.dashboard.trendsHidden", defaultValue: "Hidden", bundle: .module))
    }
}
