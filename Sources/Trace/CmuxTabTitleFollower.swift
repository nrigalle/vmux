import CmuxTrace
import Foundation

/// Keeps a terminal tab named after its Claude session. When the session is renamed (`/rename`,
/// or a rename in the history), a tab still showing the session's launch name, or the last name
/// copied to it, takes the new name; a tab the person renamed to something else is left alone.
@MainActor
final class CmuxTabTitleFollower {
    /// How often tabs are compared with their sessions' names.
    private static let pollInterval: Duration = .seconds(2)
    /// Bytes read from the start of a transcript to find the name the session was launched with.
    private static let launchNameBytes = 16 * 1_024

    private let sessions: TraceSessionsModel
    private var loop: Task<Void, Never>?
    /// Launch names by transcript path, `.some(nil)` once a transcript was read without one.
    private var launchNames: [String: String?] = [:]
    /// The last session name copied to each tab, by terminal.
    private var copied: [UUID: String] = [:]

    init(sessions: TraceSessionsModel) {
        self.sessions = sessions
    }

    /// Starts following; runs until the app quits.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.follow()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    /// Renames every named tab whose Claude session changed name since the tab took it.
    private func follow() {
        guard let contexts = AppDelegate.shared?.mainWindowContexts.values else { return }
        for workspace in contexts.flatMap({ $0.tabManager.tabs }) {
            for (panelID, title) in workspace.panelCustomTitles {
                guard let session = sessions.session(onSurface: panelID), session.id.provider == .claude,
                      let name = sessions.names[session.id] ?? session.automaticTitle,
                      name != title, title == copied[panelID] || title == launchName(of: session) else { continue }
                if workspace.setPanelCustomTitle(panelId: panelID, title: name) {
                    copied[panelID] = name
                }
            }
        }
    }

    /// The name a Claude session was launched with: its transcript's first `custom-title` line.
    /// Remembered once the transcript has content; a transcript not written yet is read again later.
    private func launchName(of session: SessionSummary) -> String? {
        if let known = launchNames[session.transcriptPath] { return known }
        guard let handle = FileHandle(forReadingAtPath: session.transcriptPath) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: Self.launchNameBytes)) ?? Data()
        guard !head.isEmpty else { return nil }
        var name: String?
        for line in head.split(separator: UInt8(ascii: "\n")) where line.count < 4_096 {
            guard let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  record["type"] as? String == "custom-title" else { continue }
            name = (record["customTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        launchNames[session.transcriptPath] = .some(name)
        return name
    }
}
