public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// The redesigned cmux sidebar: page switch, then Terminals (workspaces and history) or Workflows.
/// Spend lives in the menu bar's Usage menu, not here.
///
/// The app supplies what only it can draw: `topAccessory` (window drag strip and titlebar controls)
/// and `appFooter` (its own footer buttons). The root stays transparent so cmux's sidebar material
/// shows through.
public struct TraceSidebarView<TopAccessory: View, AppFooter: View>: View {
    private let model: TraceSidebarModel
    private let workflows: TraceWorkflowsModel
    private let settings: TraceSettings
    private let actions: TraceSidebarActions
    private let topAccessory: TopAccessory
    private let appFooter: AppFooter

    /// Creates the sidebar.
    /// - Parameters:
    ///   - model: This window's sidebar state.
    ///   - workflows: The app's workflows and runs.
    ///   - settings: Sidebar preferences.
    ///   - actions: What the sidebar asks the app to do.
    ///   - topAccessory: The app's drag strip and titlebar controls.
    ///   - appFooter: The app's own footer.
    public init(
        model: TraceSidebarModel,
        workflows: TraceWorkflowsModel,
        settings: TraceSettings,
        actions: TraceSidebarActions,
        @ViewBuilder topAccessory: () -> TopAccessory,
        @ViewBuilder appFooter: () -> AppFooter
    ) {
        self.model = model
        self.workflows = workflows
        self.settings = settings
        self.actions = actions
        self.topAccessory = topAccessory()
        self.appFooter = appFooter()
    }

    public var body: some View {
        VStack(spacing: 0) {
            topAccessory
            TracePageSwitcher(
                page: model.page,
                terminalsBadge: model.workspacesNeedingInput,
                workflowsBadge: workflows.runsNeedingAttention,
                select: { model.page = $0 }
            )
            .equatable()
            .contextMenu {
                Button(String(localized: "trace.sidebar.useClassic", defaultValue: "Use classic sidebar", bundle: .module), action: actions.useClassicSidebar)
            }
            .padding(.bottom, 4)
            Group {
                switch model.page {
                case .terminals:
                    TerminalsSidebarPage(model: model, settings: settings, actions: actions)
                case .workflows:
                    WorkflowsSidebarPage(model: model, workflows: workflows)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            appFooter
        }
        .cmuxFontMagnificationEnvironment()
    }
}
