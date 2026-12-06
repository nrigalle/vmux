// Opens the kept folder through one action for current and past teams.
import AppKit
import CmuxTrace
import Foundation

/// Prepares the team's existing folder before handing it to Finder.
@MainActor
struct HubTeamFolderAction {
    let links: TraceLinksModel

    /// Opens only this team's folder; callers can supply an opener for headless tests.
    func open(_ id: UUID, using opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }) throws {
        let folder = try links.prepareTeamFolder(of: id)
        guard opener(folder) else { throw CocoaError(.fileReadUnknown) }
    }
}
