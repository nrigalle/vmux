public import Foundation
public import Observation

/// Where the Trace preferences are kept: the calls ``TraceSettings`` makes on the person's
/// defaults, so that they can also be kept in memory, where no file is ever created.
protocol TraceSettingsStore {
    func double(forKey defaultName: String) -> Double
    func string(forKey defaultName: String) -> String?
    func stringArray(forKey defaultName: String) -> [String]?
    func dictionary(forKey defaultName: String) -> [String: Any]?
    func set(_ value: Double, forKey defaultName: String)
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

/// The person's defaults keep the preferences between launches, as they always did.
extension UserDefaults: TraceSettingsStore {}

/// Preferences kept in memory for the life of their settings: nothing is read from or written
/// to disk. For previews, tests and anything else that is given no defaults.
final class TraceSettingsMemoryStore: TraceSettingsStore {
    /// What was set, by key.
    private(set) var values: [String: Any] = [:]

    func double(forKey defaultName: String) -> Double {
        values[defaultName] as? Double ?? 0
    }

    func string(forKey defaultName: String) -> String? {
        values[defaultName] as? String
    }

    func stringArray(forKey defaultName: String) -> [String]? {
        values[defaultName] as? [String]
    }

    func dictionary(forKey defaultName: String) -> [String: Any]? {
        values[defaultName] as? [String: Any]
    }

    func set(_ value: Double, forKey defaultName: String) {
        values[defaultName] = value
    }

    func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }

    func removeObject(forKey defaultName: String) {
        values[defaultName] = nil
    }
}

/// User preferences of the Trace sidebar: stored in the defaults they are given, or kept in
/// memory when they are given none.
@MainActor
@Observable
public final class TraceSettings {
    private static let dailyBudgetKey = "cmuxTrace.dailyBudgetUSD"
    private static let sessionPermissionModeKey = "cmuxTrace.sessionPermissionMode"
    private static let workspacesPaneHeightKey = "cmuxTrace.workspacesPaneHeight"
    private static let linkPanelHiddenKey = "cmuxTrace.linkPanel.hiddenWorkspaces"
    private static let linkPanelChoicesKey = "cmuxTrace.linkPanel.chosenLinks"
    private static let linkPanelWidthKey = "cmuxTrace.linkPanel.width"
    private static let teamWorkingRulesKey = "cmuxTrace.team.workingRules"

    /// Widths the linked-sessions panel can take, in points, and the one it starts with. Only a
    /// minimum: the person widens the hub as far as they want (item 57), and the window caps
    /// what is shown (``shownLinkPanelWidth(_:maximum:)``).
    public static let linkPanelWidthRange = 360.0...
    /// The width the hub shows for the width the person set, in a window that leaves it at most
    /// `maximum` points (its area less the terminals' minimum): never more than that, never
    /// under the hub's own minimum. The set width is kept, so widening the window gives it back.
    /// - Parameter maximum: nil before the window is measured: the set width shows.
    public static func shownLinkPanelWidth(_ wanted: Double, maximum: Double?) -> Double {
        let minimum = linkPanelWidthRange.lowerBound
        guard let maximum, maximum.isFinite else { return max(wanted, minimum) }
        return max(minimum, min(wanted, maximum))
    }
    public static let defaultLinkPanelWidth = 400.0
    /// Daily API-equivalent budget in US dollars, nil when none is set.
    public var dailyBudgetUSD: Double? {
        didSet {
            if let dailyBudgetUSD, dailyBudgetUSD > 0 {
                store.set(dailyBudgetUSD, forKey: Self.dailyBudgetKey)
            } else {
                store.removeObject(forKey: Self.dailyBudgetKey)
            }
        }
    }

    /// Permissions of new and resumed sessions: the last choice made in the New session sheet,
    /// bypass until one is made.
    public var sessionPermissionMode: ClaudePermissionMode {
        didSet { store.set(sessionPermissionMode.rawValue, forKey: Self.sessionPermissionModeKey) }
    }

    /// Height of the Workspaces pane above History, in points, as the person last dragged it; nil
    /// until they do, which leaves the sidebar's default split.
    public var workspacesPaneHeight: Double? {
        didSet {
            if let workspacesPaneHeight {
                store.set(workspacesPaneHeight, forKey: Self.workspacesPaneHeightKey)
            } else {
                store.removeObject(forKey: Self.workspacesPaneHeightKey)
            }
        }
    }

    /// Workspaces in which the person hid the linked-sessions panel; it stays hidden there until
    /// they show it again, and shows in every other linked workspace.
    public var linkPanelHiddenWorkspaces: Set<UUID> {
        didSet { store.set(linkPanelHiddenWorkspaces.map(\.uuidString).sorted(), forKey: Self.linkPanelHiddenKey) }
    }

    /// Which link the panel shows in a workspace that has several, by workspace.
    public var linkPanelChoices: [UUID: UUID] {
        didSet {
            let stored = Dictionary(uniqueKeysWithValues: linkPanelChoices.map { ($0.key.uuidString, $0.value.uuidString) })
            store.set(stored, forKey: Self.linkPanelChoicesKey)
        }
    }

    /// Width of the linked-sessions panel, in points, as the person last dragged it.
    public var linkPanelWidth: Double {
        didSet { store.set(linkPanelWidth, forKey: Self.linkPanelWidthKey) }
    }

    /// Whether the hub is full screen (plan point 6): the list and the open chat side by side
    /// over the whole terminal area, which stops drawing and takes no key, until the person
    /// closes it with the same button or Escape. Kept in memory only: a launch starts with the
    /// terminals.
    public var isHubFullScreen = false

    /// The user's optional working rules, added only by the session-start hook.
    public var teamWorkingRules: String {
        didSet { store.set(teamWorkingRules, forKey: Self.teamWorkingRulesKey) }
    }

    @ObservationIgnored private let store: any TraceSettingsStore

    /// Whether the preferences are kept in memory only, and gone with these settings.
    var isKeptInMemory: Bool {
        store is TraceSettingsMemoryStore
    }

    /// Creates settings backed by `defaults`: read from them now, written to them at each change.
    public convenience init(defaults: UserDefaults) {
        self.init(store: defaults)
    }

    /// Creates settings kept in memory only: they start from the defaults of every preference,
    /// and nothing is read from or written to the person's preferences. No file is created.
    public convenience init() {
        self.init(store: TraceSettingsMemoryStore())
    }

    /// Creates settings over a store, reading what it holds.
    init(store: any TraceSettingsStore) {
        self.store = store
        let stored = store.double(forKey: Self.dailyBudgetKey)
        dailyBudgetUSD = stored > 0 ? stored : nil
        sessionPermissionMode = store.string(forKey: Self.sessionPermissionModeKey)
            .flatMap(ClaudePermissionMode.init(rawValue:)) ?? .bypassPermissions
        let paneHeight = store.double(forKey: Self.workspacesPaneHeightKey)
        workspacesPaneHeight = paneHeight > 0 ? paneHeight : nil
        linkPanelHiddenWorkspaces = Set((store.stringArray(forKey: Self.linkPanelHiddenKey) ?? []).compactMap(UUID.init(uuidString:)))
        let choices = store.dictionary(forKey: Self.linkPanelChoicesKey) as? [String: String] ?? [:]
        linkPanelChoices = Dictionary(uniqueKeysWithValues: choices.compactMap { key, value in
            UUID(uuidString: key).flatMap { workspace in UUID(uuidString: value).map { (workspace, $0) } }
        })
        let width = store.double(forKey: Self.linkPanelWidthKey)
        // Any width from the minimum up is one the person set (item 57).
        linkPanelWidth = width.isFinite && Self.linkPanelWidthRange.contains(width) ? width : Self.defaultLinkPanelWidth
        // A limit that is no whole number of the range was not chosen by the person.
        teamWorkingRules = store.string(forKey: Self.teamWorkingRulesKey) ?? ""
    }
}
