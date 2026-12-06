public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// A session's dashboard in the main area: what it is, what it cost, what it did and changed.
///
/// A fixed summary (header, six figures, two charts) above one detail area that fills the rest
/// and scrolls on its own. Opened from a history row's Details button, closed with History or
/// Escape. The transcript is read when the dashboard opens and again whenever the session
/// records new activity, keeping the last reading on screen while the next one loads.
public struct SessionDashboardView: View {
    private let model: TraceSidebarModel
    private let actions: TraceSidebarActions
    private let sessionID: SessionID
    private let format = TraceFormat()

    @State private var state: SessionDashboardState = .loading

    /// Creates the dashboard.
    /// - Parameters:
    ///   - model: The window's sidebar state, for the session's summary, name and pin.
    ///   - actions: What the dashboard asks the app to do (resume).
    ///   - sessionID: The session shown.
    public init(model: TraceSidebarModel, actions: TraceSidebarActions, sessionID: SessionID) {
        self.model = model
        self.actions = actions
        self.sessionID = sessionID
    }

    public var body: some View {
        Group {
            if let summary = model.sessions.session(sessionID) {
                GeometryReader { proxy in
                    content(summary, size: proxy.size)
                }
                .task(id: summary.lastActivityAt) { await load() }
            } else {
                Text(String(localized: "trace.dashboard.missing", defaultValue: "This session is no longer in the history.", bundle: .module))
                    .cmuxFont(size: 13)
                    .foregroundStyle(Color.traceSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.traceCanvas)
        .onExitCommand(perform: close)
        .cmuxFontMagnificationEnvironment()
    }

    /// The page for the space it has: the detail area takes what the summary leaves, and the whole
    /// page scrolls instead when that would be less than the detail area's minimum.
    @ViewBuilder
    private func content(_ summary: SessionSummary, size: CGSize) -> some View {
        let margin = SessionDashboardLayout.margin
        let layout = SessionDashboardLayout(size: CGSize(width: size.width - margin * 2, height: size.height))
        let presenter = SessionDashboardPresenter(summary: summary, format: format)
        let page = VStack(alignment: .leading, spacing: SessionDashboardLayout.gutter + 4) {
            SessionDashboardHeader(
                summary: summary,
                customName: model.sessions.names[sessionID],
                isPinned: model.sessions.pins.contains(sessionID),
                meta: presenter.meta,
                actions: headerActions(summary)
            )
            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceAttention)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case let .loaded(detail):
                SessionMetricGrid(metrics: presenter.metrics(detail), columns: layout.metricColumns)
                SessionTrendsView(context: presenter.contextChart(detail), cost: presenter.costChart(detail), layout: layout)
                SessionDetailArea(detail: detail) { path in
                    try await model.sessions.fileHistory(for: sessionID, path: path)
                }
                .frame(minHeight: SessionDashboardLayout.minimumDetailHeight, maxHeight: .infinity)
            }
        }
        .padding(margin)
        if size.height < Self.minimumPageHeight(layout) {
            ScrollView {
                page.frame(height: Self.minimumPageHeight(layout))
            }
        } else {
            page.frame(width: size.width, height: size.height)
        }
    }

    /// Height below which the page scrolls: the summary at its folded size plus the detail minimum.
    private static func minimumPageHeight(_ layout: SessionDashboardLayout) -> CGFloat {
        let headerHeight: CGFloat = 60
        let metrics = CGFloat(layout.metricRows(6)) * (SessionDashboardLayout.metricHeight + SessionDashboardLayout.gutter)
        let trends = layout.trendsFoldedByDefault ? SessionDashboardLayout.trendsHeight : SessionDashboardLayout.chartHeight
        return SessionDashboardLayout.margin * 2 + headerHeight + metrics + trends + SessionDashboardLayout.minimumDetailHeight + 48
    }

    private func headerActions(_ summary: SessionSummary) -> SessionDashboardHeader.Actions {
        let sessions = model.sessions
        let id = sessionID
        return SessionDashboardHeader.Actions(
            resume: {
                close()
                actions.resumeSession(summary)
            },
            copyChat: {
                await ConversationClipboard().copy(summary, title: sessions.names[id] ?? summary.automaticTitle ?? summary.firstPrompt ?? "")
            },
            togglePin: { Task { await sessions.setPinned(!sessions.pins.contains(id), for: id) } },
            rename: { name in Task { await sessions.rename(id, to: name) } },
            close: close
        )
    }

    /// Reads the transcript; a failed re-read keeps the last good one on screen.
    private func load() async {
        do {
            if let detail = try await model.sessions.detail(for: sessionID) {
                state = .loaded(detail)
            }
        } catch {
            if case .loaded = state { return }
            state = .failed(String(localized: "trace.dashboard.unreadable", defaultValue: "The transcript could not be read.", bundle: .module))
        }
    }

    private func close() {
        if model.dashboardSessionID == sessionID { model.dashboardSessionID = nil }
    }
}
