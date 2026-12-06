import Foundation
import Testing
@testable import CmuxTrace

/// Where the Trace preferences are kept: in the defaults they are given, as the app does, or in
/// memory for anything that is given none, where no file is ever created.
@MainActor
@Suite("Trace settings")
struct TraceSettingsTests {
    private let workspace = UUID()
    private let otherWorkspace = UUID()
    private let link = UUID()

    /// Sets every preference to something other than its default.
    private func change(_ settings: TraceSettings) {
        settings.dailyBudgetUSD = 25
        settings.sessionPermissionMode = .plan
        settings.workspacesPaneHeight = 240
        settings.linkPanelHiddenWorkspaces = [workspace, otherWorkspace]
        settings.linkPanelChoices = [workspace: link]
        settings.linkPanelWidth = 480
    }

    private func expectChanged(_ settings: TraceSettings) {
        #expect(settings.dailyBudgetUSD == 25)
        #expect(settings.sessionPermissionMode == .plan)
        #expect(settings.workspacesPaneHeight == 240)
        #expect(settings.linkPanelHiddenWorkspaces == [workspace, otherWorkspace])
        #expect(settings.linkPanelChoices == [workspace: link])
        #expect(settings.linkPanelWidth == 480)
    }

    private func expectUntouched(_ settings: TraceSettings) {
        #expect(settings.dailyBudgetUSD == nil)
        #expect(settings.sessionPermissionMode == .bypassPermissions)
        #expect(settings.workspacesPaneHeight == nil)
        #expect(settings.linkPanelHiddenWorkspaces.isEmpty)
        #expect(settings.linkPanelChoices.isEmpty)
        #expect(settings.linkPanelWidth == TraceSettings.defaultLinkPanelWidth)
    }

    /// A sidebar model over nothing on disk: its sessions model is never started.
    private func sidebar(settings: TraceSettings? = nil) -> TraceSidebarModel {
        let zone = TimeZone(identifier: "UTC")!
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-trace-settings-\(UUID().uuidString)")
        let sessions = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(claudeHomes: [], codexHome: nil, timeZone: zone, cacheURL: nil)),
            pinStore: SessionPinStore(fileURL: scratch.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: scratch.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: scratch.appendingPathComponent("state")),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: zone
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return TraceSidebarModel(sessions: sessions, settings: settings, calendar: calendar)
    }

    // MARK: In memory

    @Test func settingsGivenNoDefaultsStartFromEveryPreferencesDefaultAndKeepWhatIsSet() {
        let settings = TraceSettings()
        #expect(settings.isKeptInMemory)
        expectUntouched(settings)
        change(settings)
        expectChanged(settings)
    }

    @Test func twoSettingsKeptInMemoryShareNothing() {
        let one = TraceSettings()
        change(one)
        expectUntouched(TraceSettings())
    }

    @Test func aSidebarGivenNoSettingsKeepsItsPreferencesInMemory() {
        let model = sidebar()
        // No defaults stand behind them: nothing can reach the person's preferences folder.
        #expect(model.settings.isKeptInMemory)
        // They work all the same for the model's life.
        model.linkPanelWidth = 500
        model.settings.linkPanelHiddenWorkspaces.insert(workspace)
        #expect(model.linkPanelWidth == 500)
        #expect(model.settings.linkPanelHiddenWorkspaces == [workspace])
        // Another model starts afresh.
        #expect(sidebar().settings.linkPanelHiddenWorkspaces.isEmpty)
    }

    @Test func aSidebarGivenSettingsUsesThem() {
        let settings = TraceSettings(store: TraceSettingsMemoryStore())
        settings.linkPanelWidth = 444
        let model = sidebar(settings: settings)
        #expect(model.settings === settings)
        #expect(model.linkPanelWidth == 444)
    }

    // MARK: In the defaults they are given

    @Test func whatIsSetIsReadBackAtTheNextLaunch() {
        // One store stands for the person's defaults across two launches.
        let store = TraceSettingsMemoryStore()
        let first = TraceSettings(store: store)
        #expect(!TraceSettings(defaults: .standard).isKeptInMemory)
        expectUntouched(first)
        change(first)
        expectChanged(TraceSettings(store: store))
    }

    @Test func thePreferencesKeepTheirKeysAndTheirShapes() {
        let store = TraceSettingsMemoryStore()
        change(TraceSettings(store: store))
        #expect(Set(store.values.keys) == [
            "cmuxTrace.dailyBudgetUSD", "cmuxTrace.sessionPermissionMode", "cmuxTrace.workspacesPaneHeight",
            "cmuxTrace.linkPanel.hiddenWorkspaces", "cmuxTrace.linkPanel.chosenLinks", "cmuxTrace.linkPanel.width",
        ])
        #expect(store.values["cmuxTrace.dailyBudgetUSD"] as? Double == 25)
        #expect(store.values["cmuxTrace.sessionPermissionMode"] as? String == ClaudePermissionMode.plan.rawValue)
        #expect(store.values["cmuxTrace.workspacesPaneHeight"] as? Double == 240)
        // Workspaces as sorted strings, choices as strings by string.
        #expect(store.values["cmuxTrace.linkPanel.hiddenWorkspaces"] as? [String] == [workspace, otherWorkspace].map(\.uuidString).sorted())
        #expect(store.values["cmuxTrace.linkPanel.chosenLinks"] as? [String: String] == [workspace.uuidString: link.uuidString])
        #expect(store.values["cmuxTrace.linkPanel.width"] as? Double == 480)
    }

    @Test func aPreferenceTakenAwayLeavesNoKey() {
        let store = TraceSettingsMemoryStore()
        let settings = TraceSettings(store: store)
        change(settings)
        settings.dailyBudgetUSD = nil
        settings.workspacesPaneHeight = nil
        #expect(store.values["cmuxTrace.dailyBudgetUSD"] == nil)
        #expect(store.values["cmuxTrace.workspacesPaneHeight"] == nil)
        // A budget of nothing is no budget.
        settings.dailyBudgetUSD = 0
        #expect(store.values["cmuxTrace.dailyBudgetUSD"] == nil)
        let next = TraceSettings(store: store)
        #expect(next.dailyBudgetUSD == nil)
        #expect(next.workspacesPaneHeight == nil)
    }

    @Test func whatTheDefaultsHoldThatCannotBeUsedFallsBackToTheDefault() {
        let store = TraceSettingsMemoryStore()
        store.set("everything", forKey: "cmuxTrace.sessionPermissionMode")
        // Under the hub's minimum: not a width the person could have set.
        store.set(100.0, forKey: "cmuxTrace.linkPanel.width")
        store.set(["not a workspace", workspace.uuidString], forKey: "cmuxTrace.linkPanel.hiddenWorkspaces")
        store.set(["not a workspace": link.uuidString, workspace.uuidString: "not a link", otherWorkspace.uuidString: link.uuidString], forKey: "cmuxTrace.linkPanel.chosenLinks")
        let settings = TraceSettings(store: store)
        #expect(settings.sessionPermissionMode == .bypassPermissions)
        #expect(settings.linkPanelWidth == TraceSettings.defaultLinkPanelWidth)
        #expect(settings.linkPanelHiddenWorkspaces == [workspace])
        #expect(settings.linkPanelChoices == [otherWorkspace: link])
    }

    // MARK: The hub's width (item 57: as wide as he wants)

    @Test func aVeryWideHubSurvivesARelaunch() {
        let store = TraceSettingsMemoryStore()
        TraceSettings(store: store).linkPanelWidth = 1_400
        #expect(TraceSettings(store: store).linkPanelWidth == 1_400)
    }

    @Test func theModelTakesAnyWidthFromTheMinimumUp() {
        let model = sidebar(settings: TraceSettings(store: TraceSettingsMemoryStore()))
        model.linkPanelWidth = 1_400
        #expect(model.linkPanelWidth == 1_400)
        model.linkPanelWidth = 100
        #expect(model.linkPanelWidth == TraceSettings.linkPanelWidthRange.lowerBound)
        model.linkPanelWidth = .infinity
        #expect(model.linkPanelWidth == TraceSettings.linkPanelWidthRange.lowerBound)
    }

    @Test func theShownWidthLeavesTheTerminalsTheirMinimumAndNoMore() {
        // The window gives the hub 900 pt: a wider wish shows at 900, and comes back whole.
        #expect(TraceSettings.shownLinkPanelWidth(1_400, maximum: 900) == 900)
        #expect(TraceSettings.shownLinkPanelWidth(1_400, maximum: 2_000) == 1_400)
        #expect(TraceSettings.shownLinkPanelWidth(500, maximum: 900) == 500)
        // Never under the hub's own minimum, even in a window too narrow for both.
        #expect(TraceSettings.shownLinkPanelWidth(1_400, maximum: 100) == TraceSettings.linkPanelWidthRange.lowerBound)
        // Before the window is measured, the width he set.
        #expect(TraceSettings.shownLinkPanelWidth(1_400, maximum: nil) == 1_400)
    }
}
