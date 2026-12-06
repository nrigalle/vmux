import Bonsplit
import CMUXAgentLaunch
import CmuxPanes
import CmuxTrace
import Foundation

/// Opens agents as terminals of a workspace, the one way the Trace sidebar and workflow runs start them.
///
/// Launches are typed into the new terminal's shell. `exec` makes the agent the terminal's
/// process: quitting the agent closes its terminal.
@MainActor
struct CmuxTraceTerminalLauncher {
    /// Where a launch's terminal opens in its workspace.
    enum Place: Equatable {
        /// A pane of its own, added with cmux's automatic layout, which decides where it goes
        /// (the right-hand column fills before a new column opens). The request is made from
        /// `beside` while it is in the workspace, else from the focused terminal. In the
        /// workspace's empty pane when it has no terminal.
        case ownPane(beside: UUID?)
    }

    /// Opens a launch as a terminal of `workspace`. Returns the new panel's id, nil when
    /// nothing opened: the place asked for is gone, or cmux refused.
    /// - Parameters:
    ///   - launch: The agent and its arguments.
    ///   - workspace: Where the terminal opens.
    ///   - place: Where in the workspace; a pane of its own by default.
    ///   - focus: Whether the new terminal takes focus. Without it the keyboard stays where it
    ///     is.
    ///   - promptFile: A file whose content becomes the agent's first prompt, read by the shell when
    ///     the agent starts; for prompts too long to type.
    ///   - codexExecutable: For Codex with a prompt file, the Codex to run: cmux's wrapper is
    ///     told to start it (`CMUX_CUSTOM_CODEX_PATH`), and it runs by itself without the
    ///     wrapper. Nil runs the Codex the shell finds.
    @discardableResult
    func open(
        _ launch: AgentLaunch, in workspace: Workspace, place: Place = .ownPane(beside: nil), focus: Bool = true, promptFile: String? = nil,
        codexExecutable: String? = nil
    ) -> UUID? {
        let rendered = command(for: launch, promptFile: promptFile, codexExecutable: codexExecutable)
        // A long command (a resume's options) runs from a script: typed whole, the terminal
        // would cut it (lab 8 Oct).
        let posix = "exec " + rendered
        let short = CmuxLaunchCommand.shortTyped(posix)
        let input = short == posix ? " \(posix)\n" : " exec \(short)\n"
        let outcome: TerminalPanelCreationOutcome
        switch place {
        case let .ownPane(beside: neighbour):
            let known = neighbour.flatMap { workspace.panels[$0] == nil ? nil : $0 }
            if let anchor = known ?? workspace.focusedPanelId ?? workspace.panels.keys.first {
                outcome = workspace.newTerminalSplitOutcome(
                    from: anchor,
                    orientation: .horizontal,
                    focus: focus,
                    workingDirectory: launch.workingDirectory,
                    initialInput: input,
                    allowTextBoxFocusDefault: false,
                    autoLayout: true
                )
                if case let .created(panel) = outcome {
                    restoreFrames(afterAutomaticLayoutFrom: anchor, new: panel.id, in: workspace)
                }
            } else if let pane = workspace.bonsplitController.focusedPaneId ?? workspace.bonsplitController.allPaneIds.first {
                outcome = workspace.newTerminalSurfaceOutcome(
                    inPane: pane,
                    focus: focus,
                    workingDirectory: launch.workingDirectory,
                    initialInput: input,
                    allowTextBoxFocusDefault: false
                )
            } else {
                return nil
            }
        }
        guard case let .created(panel) = outcome else { return nil }
        if let title = launch.title {
            workspace.setPanelCustomTitle(panelId: panel.id, title: title)
        }
        return panel.id
    }

    /// Puts a workspace's terminals back at the frames its layout gives them, after a pane was
    /// added with cmux's automatic layout from a pane that layout did not split.
    ///
    /// The automatic layout retiles every pane: from the third pane on, the new one is seldom
    /// the other half of the pane the request came from. cmux still moves that pane's
    /// terminal to half of its frame ahead of the layout, as it does for a plain split, and
    /// takes that back only when the pane's frame changes. A pane that kept its frame would
    /// show its terminal at half of its width from then on.
    private func restoreFrames(afterAutomaticLayoutFrom anchor: UUID, new: UUID, in workspace: Workspace) {
        guard let from = workspace.paneId(forPanelId: anchor), let added = workspace.paneId(forPanelId: new),
              !Self.areHalvesOfOneSplit(from, added, in: workspace.bonsplitController.treeSnapshot()) else { return }
        TerminalWindowPortalRegistry.releaseProvisionalPaneGeometry(inWorkspace: workspace.id) { _ in true }
    }

    /// Whether two panes are the two halves of one split, as a pane and the pane just split
    /// from it are.
    private static func areHalvesOfOneSplit(_ one: PaneID, _ other: PaneID, in node: ExternalTreeNode) -> Bool {
        guard case let .split(split) = node else { return false }
        if case let .pane(first) = split.first, case let .pane(second) = split.second {
            return Set([first.id, second.id]) == Set([one.id.uuidString, other.id.uuidString])
        }
        return areHalvesOfOneSplit(one, other, in: split.first) || areHalvesOfOneSplit(one, other, in: split.second)
    }

    /// The agent command routed through cmux's wrapper; the prompt file, when given, is expanded by
    /// the shell as the last argument, after `--` so a prompt starting with a dash is not read as an option.
    /// A Codex executable given with a prompt file is the one run, through the wrapper or without it.
    private func command(for launch: AgentLaunch, promptFile: String?, codexExecutable: String?) -> String {
        let quoter = ShellQuoter()
        guard let promptFile else {
            switch launch.provider {
            case .claude:
                return AgentResumeArgv.renderedPortableClaudeResumeShellCommand(parts: ["claude"] + launch.arguments, quote: quoter.quote)
            case .codex:
                return AgentResumeArgv.renderedPortableCodexResumeShellCommand(parts: ["codex"] + launch.arguments, quote: quoter.quote)
            }
        }
        // Passes the saved brief once at launch; a script keeps the typed command short.
        let posix: String
        switch launch.provider {
        case .claude:
            let words = [AgentResumeArgv.claudeWrapperShellExecutableToken] + launch.arguments.map(quoter.quote)
            posix = CmuxLaunchCommand.posixCommand(agent: words, promptFile: promptFile)
        case .codex:
            if let codexExecutable, !codexExecutable.isEmpty {
                let words = [AgentResumeArgv.codexWrapperShellExecutableToken(fallbackExecutable: codexExecutable)] + launch.arguments.map(quoter.quote)
                posix = CmuxLaunchCommand.posixCommand(agent: words, promptFile: promptFile, environment: ["CMUX_CUSTOM_CODEX_PATH": codexExecutable])
            } else {
                let words = [AgentResumeArgv.codexWrapperShellExecutableToken] + launch.arguments.map(quoter.quote)
                posix = CmuxLaunchCommand.posixCommand(agent: words, promptFile: promptFile)
            }
        }
        if let script = CmuxLaunchCommand.scriptCommand(promptFile: promptFile, posixCommand: posix) { return script }
        switch launch.provider {
        case .claude: return AgentResumeArgv.portableClaudeResumeShellCommand(posixCommand: posix)
        case .codex: return AgentResumeArgv.portableCodexResumeShellCommand(posixCommand: posix)
        }
    }
}
