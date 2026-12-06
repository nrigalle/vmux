internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// The Terminals page: the workspaces pane, then the history pane, split by a line the person drags
/// to show more of one or the other.
///
/// Each pane scrolls on its own under its pinned header; History keeps its search and filters
/// pinned too, and groups sessions by day under sticky headers. Every row value is computed here,
/// above the lazy lists, so rows receive values and closures only. A one-minute timeline keeps
/// relative texts current.
struct TerminalsSidebarPage: View {
    let model: TraceSidebarModel
    let settings: TraceSettings
    let actions: TraceSidebarActions

    private let format = TraceFormat()

    var body: some View {
        TimelineView(.everyMinute) { context in
            GeometryReader { proxy in
                content(now: context.date, height: proxy.size.height)
            }
        }
    }

    private func content(now: Date, height: CGFloat) -> some View {
        let presenter = WorkspacePresenter(sessions: model.sessions, format: format, now: now)
        let workspaceRows = model.workspaces.filter { !$0.isPlaceholder && $0.workflowRunID == nil }.map { workspace in
            var row = presenter.row(for: workspace, isSelected: workspace.id == model.selectedWorkspaceID)
            row.linkedSessions = HubRoster.count(in: model.links.activeLinks(inWorkspace: workspace.id))
            row.showsLinkPanel = row.isSelected && model.panelLink != nil
            return row
        }
        let presentedWorkspace = model.presentedWorkspaceID.flatMap { id in model.workspaces.first { $0.id == id } }
        let workspaceDetails = presentedWorkspace.map(presenter.details(for:))
        let split = TraceSidebarSplit(totalHeight: height)
        let range = split.workspacesRange
        let paneHeight = split.workspacesHeight(preferred: settings.workspacesPaneHeight.map { CGFloat($0) }, rows: workspaceRows.count)
        return VStack(spacing: 0) {
            workspacesPane(workspaceRows, details: workspaceDetails)
                .frame(height: paneHeight, alignment: .top)
                .clipped()
            TraceSplitDivider(
                height: paneHeight,
                range: range,
                resize: { settings.workspacesPaneHeight = Double($0) },
                reset: { settings.workspacesPaneHeight = nil }
            )
            historyPane(now: now)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func workspacesPane(_ rows: [WorkspaceRowValue], details: WorkspaceDetailsValue?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TraceSectionHeader(
                title: String(localized: "trace.section.workspaces", defaultValue: "Workspaces", bundle: .module),
                count: rows.count,
                actions: [
                    linkPanelSwitch,
                    TraceSectionHeader.Action(
                        systemImage: "plus",
                        help: String(localized: "trace.addWorkspace.title", defaultValue: "New workspace", bundle: .module),
                        perform: { model.sheet = .addWorkspace }
                    ),
                ].compactMap { $0 }
            )
            if rows.isEmpty {
                Text(String(localized: "trace.section.noWorkspaces", defaultValue: "No workspaces", bundle: .module))
                    .cmuxFont(size: 12)
                    .foregroundStyle(Color.traceSecondary)
                    .padding(.leading, 18)
                    .frame(height: TraceMetrics.workspaceRowHeight, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            workspaceRow(row, details: details?.workspaceID == row.id ? details : nil)
                        }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    /// The linked-sessions panel's switch, only where the window has no title bar to hold it
    /// (minimal mode) and the workspace on screen has linked sessions.
    private var linkPanelSwitch: TraceSectionHeader.Action? {
        guard model.showsLinkPanelSwitchInSidebar else { return nil }
        switch model.linkPanelSwitch {
        case .unavailable:
            return nil
        case .shows:
            return TraceSectionHeader.Action(
                systemImage: "sidebar.right",
                help: String(localized: "trace.link.panelShow", defaultValue: "Show Startup Hub (⌃⌘L)", bundle: .module),
                perform: { model.toggleLinkPanel() }
            )
        case .hides:
            return TraceSectionHeader.Action(
                systemImage: "sidebar.right",
                help: String(localized: "trace.link.panelHide", defaultValue: "Hide Startup Hub (⌃⌘L)", bundle: .module),
                isOn: true,
                perform: { model.toggleLinkPanel() }
            )
        }
    }

    private func historyPane(now: Date) -> some View {
        let historyPresenter = HistoryPresenter(format: format, now: now, live: liveSessions)
        let groups = historyPresenter.groups(for: model.history.rows)
        let count = groups.reduce(0) { $0 + $1.rows.count }
        return VStack(alignment: .leading, spacing: 0) {
            TraceSectionHeader(
                title: String(localized: "trace.section.history", defaultValue: "History", bundle: .module),
                count: count
            )
            HistoryFilterBar(filter: historyFilter, folders: model.history.folders)
                .padding(.bottom, 8)
            if groups.isEmpty {
                HistoryEmptyState(
                    isLoading: !model.sessions.snapshot.isComplete,
                    isFiltered: model.history.filter.isActive,
                    clearFilters: model.history.clearFilters
                )
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                                    historyRow(row, showsSeparator: index < group.rows.count - 1)
                                }
                            } header: {
                                HistoryDayHeader(title: group.title)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    /// Sessions an agent still runs in one of the window's terminals, and what it is doing.
    private var liveSessions: [SessionID: HistoryRowValue.Live] {
        var live: [SessionID: HistoryRowValue.Live] = [:]
        for workspace in model.workspaces {
            for panel in workspace.agentPanels {
                guard let id = model.sessions.session(onSurface: panel.panelID)?.id else { continue }
                switch panel.activity {
                case .needsInput: live[id] = .needsYou
                case .running: live[id] = live[id] ?? .running
                case .idle, .unknown: continue
                }
            }
        }
        return live
    }

    private func workspaceRow(_ row: WorkspaceRowValue, details: WorkspaceDetailsValue?) -> some View {
        WorkspaceRowView(
            value: row,
            isPresentingDetails: details != nil,
            actions: WorkspaceRowActions(
                select: { actions.selectWorkspace(row.id) },
                newSession: { model.openNewSession(inWorkspace: row.id) },
                showDetails: { model.presentedWorkspaceID = model.presentedWorkspaceID == row.id ? nil : row.id },
                linkSessions: {
                    model.presentedWorkspaceID = nil
                    model.sheet = .linkSessions(workspaceID: row.id)
                },
                showLink: {
                    // The chip shows the panel, or hides it when it already shows this workspace's link.
                    if model.selectedWorkspaceID == row.id {
                        model.toggleLinkPanel()
                    } else {
                        actions.selectWorkspace(row.id)
                        model.settings.linkPanelHiddenWorkspaces.remove(row.id)
                    }
                },
                close: {
                    model.presentedWorkspaceID = nil
                    actions.closeWorkspace(row.id)
                },
                rename: { actions.renameWorkspace(row.id, $0) }
            )
        )
        .equatable()
        .popover(isPresented: presentationBinding(isPresented: details != nil) { model.presentedWorkspaceID = nil }, arrowEdge: .trailing) {
            if let details {
                WorkspaceDetailsView(
                    value: details,
                    openTerminal: { panel in
                        model.presentedWorkspaceID = nil
                        actions.focusTerminal(row.id, panel)
                    },
                    newSession: {
                        model.presentedWorkspaceID = nil
                        model.openNewSession(inWorkspace: row.id)
                    },
                    linkSessions: {
                        model.presentedWorkspaceID = nil
                        model.sheet = .linkSessions(workspaceID: row.id)
                    }
                )
            }
        }
    }

    private func historyRow(_ row: HistoryRowValue, showsSeparator: Bool) -> some View {
        HistoryRowView(value: row, isPresentingDetails: model.dashboardSessionID == row.id, showsSeparator: showsSeparator, actions: historyActions(for: row))
            .equatable()
    }

    private func historyActions(for row: HistoryRowValue) -> HistoryRowActions {
        let sessions = model.sessions
        return HistoryRowActions(
            resume: {
                if model.dashboardSessionID == row.id { model.dashboardSessionID = nil }
                if let summary = sessions.session(row.id) { actions.resumeSession(summary) }
            },
            copyChat: {
                guard let summary = sessions.session(row.id) else { return false }
                return await ConversationClipboard().copy(summary, title: row.title)
            },
            togglePin: { Task { await sessions.setPinned(!row.isPinned, for: row.id) } },
            revealTranscript: {
                guard let summary = sessions.session(row.id) else { return }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: summary.transcriptPath)])
            },
            showDetails: { model.dashboardSessionID = row.id }
        )
    }

    private var historyFilter: Binding<HistoryFilter> {
        Binding { model.history.filter } set: { model.history.filter = $0 }
    }

    private func presentationBinding(isPresented: Bool, dismiss: @escaping () -> Void) -> Binding<Bool> {
        Binding { isPresented } set: { if !$0 { dismiss() } }
    }
}
