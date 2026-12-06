public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// Presents a window's Trace sheets (New workspace, New session, Start a team) from the view the
/// app mounts it on.
///
/// The app mounts it on the main area, which stays in the window when the sidebar is hidden, so
/// the main area's own buttons can open the sheets too.
public struct TraceSheetsModifier: ViewModifier {
    private let model: TraceSidebarModel
    private let settings: TraceSettings
    private let actions: TraceSidebarActions

    /// Creates the modifier.
    /// - Parameters:
    ///   - model: The window's sidebar state; its ``TraceSidebarModel/sheet`` drives presentation.
    ///   - settings: Preferences; New session starts from, and remembers, the permission choice.
    ///   - actions: What the sheets ask the app to do.
    public init(model: TraceSidebarModel, settings: TraceSettings, actions: TraceSidebarActions) {
        self.model = model
        self.settings = settings
        self.actions = actions
    }

    /// Starts a VAS from what its window holds: the app creates the CEO and the CTO, then the
    /// team. Started, the window closes and the hub shows the team. Failed, the window stays as
    /// the person left it, with the reason this returns.
    /// - Returns: Why the team did not start, nil when it did.
    /// - Parameter projectName: The project name he chose, saved on the team once it started.
    func startVAS(inWorkspace workspaceID: UUID, brief: String, hires: HubHirePermissions, projectName: String? = nil) async -> String? {
        let brief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        switch await actions.startVAS(workspaceID, brief, hires.forTeam) {
        case let .started(linkID):
            // His name for the project: the team was given one made from the workspace.
            if let name = projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                _ = try? model.links.setProjectName(name, in: linkID)
            }
            if case .linkSessions? = model.sheet { model.sheet = nil }
            if let link = model.links.link(linkID) { model.showLink(link) }
            return nil
        case let .failed(reason):
            let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return reason.isEmpty ? String(localized: "trace.hub.vas.notStarted", defaultValue: "The team could not be started.", bundle: .module) : reason
        }
    }

    public func body(content: Content) -> some View {
        content
        .sheet(item: Binding { model.sheet } set: { model.sheet = $0 }) { sheet in
            Group {
                switch sheet {
                case .addWorkspace:
                    AddWorkspaceSheet(
                        create: { name, folder in
                            model.sheet = nil
                            actions.addWorkspace(name, folder)
                        },
                        cancel: { model.sheet = nil }
                    )
                case let .newSession(target):
                    NewSessionSheet(
                        target: target,
                        permissionMode: settings.sessionPermissionMode,
                        loadCodexModels: actions.codexModels,
                        start: { request in
                            model.sheet = nil
                            settings.sessionPermissionMode = request.permissionMode
                            actions.startSessions(request, target.workspaceID)
                        },
                        cancel: { model.sheet = nil }
                    )
                case let .linkSessions(workspaceID):
                    TeamStartSheet(
                        workspaceName: model.workspaces.first { $0.id == workspaceID }?.title ?? "",
                        seats: actions.vasSeats,
                        start: { brief, hires, name in await startVAS(inWorkspace: workspaceID, brief: brief, hires: hires, projectName: name) },
                        cancel: { model.sheet = nil },
                        takenNames: model.links.projectNames(besides: nil)
                    )
                case .dailyBudget:
                    DailyBudgetSheet(
                        current: settings.dailyBudgetUSD,
                        save: { amount in
                            settings.dailyBudgetUSD = amount
                            model.sheet = nil
                        },
                        cancel: { model.sheet = nil }
                    )
                }
            }
            .cmuxFontMagnificationEnvironment()
        }
    }
}
