public import CmuxTrace
public import SwiftUI

/// What the Usage menu of the menu bar shows: spend today, over the last 30 days and in total,
/// each with its split between Claude and Codex, then today's budget when one is set.
///
/// It sits inside a system menu, so it uses the system's own text colors and sizes rather than
/// the sidebar's, and follows the menu in light and dark.
public struct UsageMenuCard: View {
    /// Width of the card, in points.
    public static let width: CGFloat = 300

    private let summary: UsageSummary
    private let dailyBudget: Double?
    private let isComplete: Bool
    private let format: TraceFormat

    /// Creates the card.
    /// - Parameters:
    ///   - summary: The spend to show.
    ///   - dailyBudget: Today's budget in US dollars, nil when none is set.
    ///   - isComplete: False while the first reading of the transcripts is still running, so the
    ///     amounts are still growing.
    public init(summary: UsageSummary, dailyBudget: Double?, isComplete: Bool) {
        self.summary = summary
        self.dailyBudget = dailyBudget
        self.isComplete = isComplete
        format = TraceFormat()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            period(String(localized: "trace.usage.today", defaultValue: "Today", bundle: .module), summary.today, detail: nil)
            separator
            period(String(localized: "trace.usage.thirtyDays", defaultValue: "Last 30 days", bundle: .module), summary.lastThirtyDays, detail: nil)
            separator
            period(String(localized: "trace.usage.total", defaultValue: "Total", bundle: .module), summary.allTime, detail: totalDetail)
            if let dailyBudget {
                separator
                budget(dailyBudget)
            }
            Text(footnote)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// One period: its name and amount, then each agent's part.
    private func period(_ title: String, _ period: UsageSummary.Period, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 12)
                Text(format.cost(period.total))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            ForEach(SessionProvider.allCases, id: \.self) { provider in
                HStack(spacing: 6) {
                    WorkflowProviderMark(provider: provider, size: 12)
                        .frame(width: 16)
                    Text(provider.displayName)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(format.cost(period.cost(of: provider)))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// Today's spend against the budget, with a thin track that turns red once it is passed.
    private func budget(_ amount: Double) -> some View {
        let fraction = amount > 0 ? summary.today.total.usd / amount : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "trace.usage.budgetToday", defaultValue: "Today’s budget", bundle: .module))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 12)
                Text(String.localizedStringWithFormat(
                    String(localized: "trace.usage.spentOfBudget", defaultValue: "%1$@ of %2$@", bundle: .module),
                    format.cost(summary.today.total), format.budget(amount)
                ))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(fraction >= 1 ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(fraction >= 1 ? Color.red : Color.accentColor)
                        .frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var separator: some View {
        Rectangle().fill(.quaternary).frame(height: 1)
    }

    /// "since 12 May 2026", the first day the transcripts on this Mac hold.
    private var totalDetail: String? {
        guard let firstDay = summary.firstDay else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(firstDay.ordinal) * 86_400)
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return String.localizedStringWithFormat(
            String(localized: "trace.usage.since", defaultValue: "since %@", bundle: .module),
            date.formatted(style)
        )
    }

    /// What the numbers are, and what an asterisk or a first reading still running means.
    private var footnote: String {
        var parts = [String(localized: "trace.usage.notABill", defaultValue: "Estimates at API prices, not a bill.", bundle: .module)]
        if !summary.allTime.total.isComplete {
            parts.append(String(localized: "trace.usage.partial", defaultValue: "* Some usage has no known price: the amount is a minimum.", bundle: .module))
        }
        if !isComplete {
            parts.append(String(localized: "trace.usage.stillReading", defaultValue: "Still reading past sessions: amounts are growing.", bundle: .module))
        }
        return parts.joined(separator: " ")
    }
}
