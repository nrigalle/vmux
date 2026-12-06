import CmuxTrace
import Foundation

/// A window's model over a throwaway folder, with one workspace selected: what a test needs to
/// see what the hub keeps in the model and what it asks of it.
///
/// Nothing is read from the person's home and nothing is started; the folder goes with the value.
@MainActor
final class HubTestWindow {
    /// Where a test window keeps its links.
    enum Storage {
        /// Nowhere: the links live in memory, and nothing can fail to save.
        case memory
        /// A file in the window's own folder; ``HubTestWindow/stopSaving()`` makes its saves fail.
        case file
        /// A file where nothing can be written: every save fails from the first.
        case unwritable
    }

    let directory: URL
    let model: TraceSidebarModel
    /// The workspace the window shows.
    let workspaceID = UUID()
    /// A second workspace, without a team, for coming and going.
    let otherWorkspaceID = UUID()

    init(storage: Storage = .memory) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cmux-trace-ui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = Self.linksFolder(in: directory)
        if storage == .unwritable { try Self.block(folder) }
        let linksFile = storage == .memory ? nil : folder.appendingPathComponent("links.json")
        let zone = TimeZone(identifier: "UTC") ?? .gmt
        let sessions = TraceSessionsModel(
            index: SessionIndex(configuration: SessionIndexConfiguration(
                claudeHomes: [directory.appendingPathComponent("claude")],
                codexHome: directory.appendingPathComponent("codex"),
                timeZone: zone,
                cacheURL: nil
            )),
            pinStore: SessionPinStore(fileURL: directory.appendingPathComponent("pins.json")),
            nameStore: SessionNameStore(fileURL: directory.appendingPathComponent("names.json")),
            placementDirectory: AgentHookSessionDirectory(stateDirectory: directory.appendingPathComponent("state")),
            watcher: TranscriptChangeWatcher(folders: []),
            timeZone: zone
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Preferences in memory: a test that shows or hides the hub leaves no file behind.
        model = TraceSidebarModel(sessions: sessions, links: TraceLinksModel(fileURL: linksFile), settings: TraceSettings(defaults: MemoryDefaults()), calendar: calendar)
        let workspace = TraceWorkspaceSnapshot(
            id: workspaceID, title: "billing-export", directory: nil, gitBranch: nil, isGitDirty: false, pullRequestNumber: nil,
            listeningPorts: [], unreadCount: 0, latestNotificationText: nil, isPinned: false, agentPanels: []
        )
        model.update(workspaces: [workspace], selectedWorkspaceID: workspaceID)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// From now on every save of the links fails, as on a disk that stopped taking writes. For
    /// a window made with ``Storage/file``: what it saved before stays in its model.
    func stopSaving() throws {
        try Self.block(Self.linksFolder(in: directory))
    }

    /// The folder that holds a window's links file, when it has one.
    private static func linksFolder(in directory: URL) -> URL {
        directory.appendingPathComponent("links", isDirectory: true)
    }

    /// Puts a plain file where a folder is expected, so that folder can never be made or
    /// written into.
    private static func block(_ folder: URL) throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try Data("x".utf8).write(to: folder)
    }

    /// Shows another workspace in the window, or with false comes back to its own: what a
    /// click on a workspace's row in the sidebar does to the window's model.
    func showAnotherWorkspace(_ isAnother: Bool) {
        func snapshot(_ id: UUID, _ title: String) -> TraceWorkspaceSnapshot {
            TraceWorkspaceSnapshot(
                id: id, title: title, directory: nil, gitBranch: nil, isGitDirty: false, pullRequestNumber: nil,
                listeningPorts: [], unreadCount: 0, latestNotificationText: nil, isPinned: false, agentPanels: []
            )
        }
        model.update(
            workspaces: [snapshot(workspaceID, "billing-export"), snapshot(otherWorkspaceID, "docs-site")],
            selectedWorkspaceID: isAnother ? otherWorkspaceID : workspaceID
        )
    }

    /// Links fresh sessions of the window's workspace under these names and returns the link.
    func link(_ names: [String]) throws -> SessionLink {
        let members = names.map { SessionLinkMember(panelID: UUID(), sessionID: nil, provider: .claude, name: $0, role: "") }
        let id = try model.links.create(workspaceID: workspaceID, workspaceName: "billing-export", members: members, brief: "", ceo: members.first?.panelID)
        guard let link = model.links.link(id) else { throw SessionLinkError.notLinked }
        return link
    }

    /// Whether this build's model refuses to start a team it cannot save: an older model kept
    /// the team in memory and said nothing.
    static var modelRefusesATeamItCannotSave: Bool {
        guard let window = try? HubTestWindow(storage: .unwritable) else { return false }
        do {
            _ = try window.link(["Alpha", "Bravo"])
            return false
        } catch {
            return error as? SessionLinkError == .notSaved
        }
    }

    /// Whether this build's model refuses a message it cannot save, as the hub expects it to:
    /// an older model queued the message in memory and said nothing. The team is started while
    /// saving works, since a model that refuses what it cannot save starts none otherwise.
    static var modelRefusesWhatItCannotSave: Bool {
        guard let window = try? HubTestWindow(storage: .file), let link = try? window.link(["Alpha", "Bravo"]), (try? window.stopSaving()) != nil else { return false }
        do {
            _ = try window.model.links.sendFromOwner(in: link.id, to: [link.members[0].panelID], text: "probe")
            return false
        } catch {
            return error == .notSaved
        }
    }
}

/// Preferences kept in memory, so a test leaves no file among the person's own preferences.
/// Used on the main actor only.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }

    override func removeObject(forKey defaultName: String) {
        values[defaultName] = nil
    }
}
