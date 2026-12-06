internal import AppKit
import CmuxFoundation
import CmuxTrace
import SwiftUI

/// One workspace: unread badge, title and today's spend, then one status line. New session,
/// details and close on hover; the context menu renames it in place, copies its name, and adds
/// the folder's actions.
struct WorkspaceRowView: View, Equatable {
    let value: WorkspaceRowValue
    let isPresentingDetails: Bool
    let actions: WorkspaceRowActions

    @State private var isHovering = false
    /// The name being typed while the row is renamed in place, nil otherwise.
    @State private var draftName: String?
    @FocusState private var isNameFocused: Bool

    nonisolated static func == (lhs: WorkspaceRowView, rhs: WorkspaceRowView) -> Bool {
        lhs.value == rhs.value && lhs.isPresentingDetails == rhs.isPresentingDetails
    }

    var body: some View {
        let showsActions = isHovering || isPresentingDetails
        Button(action: actions.select) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    if value.unreadCount > 0 {
                        UnreadBadge(count: value.unreadCount)
                    }
                }
                .frame(minWidth: 16, minHeight: 18)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        if let draft = draftName {
                            TextField("", text: Binding(get: { draft }, set: { draftName = $0 }))
                                .textFieldStyle(.plain)
                                .cmuxFont(size: 13, weight: .medium)
                                .foregroundStyle(Color.traceText)
                                .focused($isNameFocused)
                                .onSubmit(commitRename)
                                .onExitCommand { draftName = nil }
                                .onChange(of: isNameFocused) { _, focused in
                                    if !focused { commitRename() }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(value.title)
                                .cmuxFont(size: 13, weight: .medium)
                                .foregroundStyle(Color.traceText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if value.linkedSessions > 0 {
                            Button(action: actions.showLink) {
                                HStack(spacing: 3) {
                                    Image(systemName: "link")
                                        .cmuxFont(size: 10, weight: .semibold)
                                    Text(value.linkedSessions, format: .number)
                                        .cmuxFont(size: 11, monospacedDigit: true)
                                }
                                .foregroundStyle(Color.traceSecondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(value.showsLinkPanel
                                ? String(localized: "trace.link.panelHideMenu", defaultValue: "Hide Startup Hub", bundle: .module)
                                : String(localized: "trace.link.panelShowMenu", defaultValue: "Show Startup Hub", bundle: .module))
                            .opacity(showsActions ? 0 : 1)
                        }
                        if let cost = value.todayCost {
                            Text(cost)
                                .cmuxFont(size: 12, monospacedDigit: true)
                                .foregroundStyle(Color.traceTertiary)
                                .opacity(showsActions ? 0 : 1)
                        }
                    }
                    .frame(height: 18)
                    Text(value.statusLine)
                        .cmuxFont(size: 12)
                        .foregroundStyle(value.isUrgent ? Color.traceAttention : Color.traceSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(height: TraceMetrics.workspaceRowHeight, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: TraceMetrics.controlRadius, style: .continuous)
                    .fill(value.isSelected ? Color.traceSelection : (isHovering ? Color.traceControl : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if showsActions {
                HStack(spacing: 2) {
                    TraceIconButton(
                        systemImage: "plus",
                        help: String(localized: "trace.newSession.title", defaultValue: "New session", bundle: .module),
                        action: actions.newSession
                    )
                    TraceIconButton(
                        systemImage: "info",
                        help: String(localized: "trace.workspace.details", defaultValue: "Details", bundle: .module),
                        isOn: isPresentingDetails,
                        action: actions.showDetails
                    )
                    TraceIconButton(
                        systemImage: "xmark",
                        help: String(localized: "trace.workspace.close", defaultValue: "Close workspace", bundle: .module),
                        action: actions.close
                    )
                }
                .padding(.top, 7)
                .padding(.trailing, 8)
            }
        }
        .contextMenu {
            Button(String(localized: "trace.newSession.title", defaultValue: "New session", bundle: .module), action: actions.newSession)
            Button(String(localized: "trace.workspace.details", defaultValue: "Details", bundle: .module), action: actions.showDetails)
            // Team mode removed: no team can be started.
            if TraceTeamMode.isEnabled {
                Button(String(localized: "trace.link.menu", defaultValue: "Start a team…", bundle: .module), systemImage: "person.2", action: actions.linkSessions)
            }
            if value.linkedSessions > 0 {
                Button(
                    value.showsLinkPanel
                        ? String(localized: "trace.link.panelHideMenu", defaultValue: "Hide Startup Hub", bundle: .module)
                        : String(localized: "trace.link.panelShowMenu", defaultValue: "Show Startup Hub", bundle: .module),
                    systemImage: "sidebar.right",
                    action: actions.showLink
                )
            }
            Divider()
            Button(String(localized: "trace.workspace.rename", defaultValue: "Rename…", bundle: .module)) {
                draftName = value.title
                isNameFocused = true
            }
            Button(String(localized: "trace.workspace.copyName", defaultValue: "Copy name", bundle: .module)) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value.title, forType: .string)
            }
            if let directory = value.directory {
                Divider()
                Button(String(localized: "trace.workspace.showInFinder", defaultValue: "Show in Finder", bundle: .module)) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: directory)])
                }
                Button(String(localized: "trace.workspace.copyPath", defaultValue: "Copy path", bundle: .module)) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(directory, forType: .string)
                }
            }
            Divider()
            Button(String(localized: "trace.workspace.close", defaultValue: "Close workspace", bundle: .module), role: .destructive, action: actions.close)
        }
        .padding(.horizontal, TraceMetrics.rowInset)
        .onHover { isHovering = $0 }
        .onChange(of: draftName != nil) { _, renaming in
            if renaming { isNameFocused = true }
        }
        .accessibilityIdentifier("sidebarWorkspace.\(value.id.uuidString)")
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(value.isSelected ? .isSelected : [])
    }

    /// Applies the typed name, when it changed, and leaves the rename.
    private func commitRename() {
        guard let draft = draftName else { return }
        draftName = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != value.title { actions.rename(name) }
    }
}
