import CmuxTrace
import Foundation
import SwiftUI

/// Turns a session's summary and transcript reading into the dashboard's localized values.
struct SessionDashboardPresenter {
    let summary: SessionSummary
    let format: TraceFormat

    private let contextWindows = ContextWindowSizes()

    /// Provider, model, folder, branch and start, joined on one line.
    var meta: String {
        var parts = [summary.id.provider.displayName]
        if let model = summary.model {
            parts.append(AgentModelOption.claudeModels.first { $0.modelID == model }?.displayName ?? model)
        }
        if let cwd = summary.cwd { parts.append(format.abbreviatedPath(cwd)) }
        if let branch = summary.gitBranch { parts.append(branch) }
        if let started = summary.startedAt {
            parts.append(started.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: format.locale)))
        }
        return parts.joined(separator: " · ")
    }

    /// The six summary figures: duration, tool calls, API equivalent, context, tokens, changes.
    func metrics(_ detail: SessionDetail) -> [SessionMetric] {
        let tokens = summary.usage.tokens
        let inputTokens = tokens.uncachedInput + tokens.cachedInput + tokens.cacheWrite
        let context = contextShare(detail)
        return [
            SessionMetric(
                id: "duration",
                systemImage: "clock",
                label: String(localized: "trace.dashboard.duration", defaultValue: "Duration", bundle: .module),
                value: detail.duration.map(format.duration) ?? "-",
                note: String.localizedStringWithFormat(
                    String(localized: "trace.dashboard.lastActivity", defaultValue: "Last activity %@", bundle: .module),
                    summary.lastActivityAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: format.locale))
                )
            ),
            SessionMetric(
                id: "tools",
                systemImage: "wrench.and.screwdriver",
                label: String(localized: "trace.dashboard.toolCalls", defaultValue: "Tool calls", bundle: .module),
                value: detail.toolCalls.formatted(.number.locale(format.locale)),
                note: detail.failedToolCalls > 0
                    ? String.localizedStringWithFormat(String(localized: "trace.dashboard.failedCount", defaultValue: "%lld failed", bundle: .module), Int64(detail.failedToolCalls))
                    : "",
                noteTint: .traceError
            ),
            SessionMetric(
                id: "cost",
                systemImage: "dollarsign.circle",
                label: String(localized: "trace.session.apiEquivalent", defaultValue: "API equivalent", bundle: .module),
                value: format.cost(summary.usage.cost),
                note: summary.usage.cost.isComplete && !summary.hasSkippedLines
                    ? ""
                    : String(localized: "trace.dashboard.lowerBound", defaultValue: "Lower bound: some usage has no published rate", bundle: .module)
            ),
            SessionMetric(
                id: "context",
                systemImage: "gauge.with.dots.needle.50percent",
                label: String(localized: "trace.dashboard.context", defaultValue: "Context", bundle: .module),
                value: context.map { $0.share.formatted(.percent.precision(.fractionLength(0)).locale(format.locale)) } ?? "-",
                note: context.map { "\(format.tokens($0.used)) / \(format.tokens($0.window))" } ?? "",
                noteTint: context.map { $0.share > 0.8 ? .traceAttention : .traceTertiary } ?? .traceTertiary
            ),
            SessionMetric(
                id: "tokens",
                systemImage: "number",
                label: String(localized: "trace.session.tokens", defaultValue: "Tokens", bundle: .module),
                value: format.tokens(inputTokens + tokens.output),
                note: String.localizedStringWithFormat(
                    String(localized: "trace.dashboard.tokensInOut", defaultValue: "%1$@ in · %2$@ out", bundle: .module),
                    format.tokens(inputTokens),
                    format.tokens(tokens.output)
                )
            ),
            SessionMetric(
                id: "changes",
                systemImage: "plusminus",
                label: String(localized: "trace.dashboard.changes", defaultValue: "Changes", bundle: .module),
                value: "+\(detail.linesAdded) -\(detail.linesRemoved)",
                note: String.localizedStringWithFormat(
                    String(localized: "trace.dashboard.fileCount", defaultValue: "%lld files", bundle: .module),
                    Int64(detail.filesTouched.count + detail.memoryEdits.count)
                )
            ),
        ]
    }

    /// Context in use after each response, with the model's window as the ceiling.
    func contextChart(_ detail: SessionDetail) -> SessionChart {
        let window = summary.model.map { Double(contextWindows.tokens(forModel: $0)) }
        return SessionChart(
            title: String(localized: "trace.dashboard.context", defaultValue: "Context", bundle: .module),
            headline: detail.contextTimeline.last.map { format.tokens(Int($0.value)) } ?? "-",
            points: detail.contextTimeline,
            tint: .traceAccent,
            ceiling: window,
            axisLabel: { format.tokens(Int($0)) }
        )
    }

    /// API-equivalent cost accumulated over the session.
    func costChart(_ detail: SessionDetail) -> SessionChart {
        SessionChart(
            title: String(localized: "trace.session.apiEquivalent", defaultValue: "API equivalent", bundle: .module),
            headline: format.cost(summary.usage.cost),
            points: detail.costTimeline,
            tint: .traceAccent,
            ceiling: nil,
            axisLabel: { format.usd($0) }
        )
    }

    /// Latest prompt size against the model's window, nil when either is unknown.
    private func contextShare(_ detail: SessionDetail) -> (used: Int, window: Int, share: Double)? {
        guard let model = summary.model,
              let used = detail.contextTimeline.last.map({ Int($0.value) }) ?? summary.contextTokens else { return nil }
        let window = contextWindows.tokens(forModel: model)
        guard window > 0 else { return nil }
        return (used, window, contextWindows.usage(promptTokens: used, model: model))
    }
}
