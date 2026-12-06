internal import AppKit
import CmuxTrace
import Foundation

/// Copies a session's conversation to the pasteboard as Markdown: one section per message.
@MainActor
struct ConversationClipboard {
    /// Reads the transcript off the main actor, then replaces the pasteboard contents.
    /// - Returns: Whether a conversation was copied.
    @discardableResult
    func copy(_ summary: SessionSummary, title: String) async -> Bool {
        let path = summary.transcriptPath
        let excerpt = await Task.detached(priority: .userInitiated) {
            try? ConversationReader().read(path: path)
        }.value
        guard let excerpt, !excerpt.turns.isEmpty else { return false }

        let you = String(localized: "trace.chat.you", defaultValue: "You", bundle: .module)
        let assistant = summary.id.provider.displayName
        var sections = ["# \(title)"]
        if excerpt.isTruncated {
            sections.append("> " + String(localized: "trace.chat.partial", defaultValue: "Partial export: the oldest messages or the longest texts were left out.", bundle: .module))
        }
        for turn in excerpt.turns {
            sections.append("## \(turn.role == .user ? you : assistant)\n\n\(turn.text)")
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(sections.joined(separator: "\n\n") + "\n", forType: .string)
    }
}
