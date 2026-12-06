import Foundation
@testable import CmuxTrace

extension SessionLink {
    /// The posts the retention rule keeps, found the slow and plain way: what
    /// ``TraceLinksModel/stored(_:)`` is checked against. A post with a delivery still open
    /// (waiting or being typed); a post for the person they have not read; the person's latest message
    /// to each member; a post carrying
    /// a draft not used yet; and the newest settled posts.
    /// - Parameter limit: How many settled posts are kept.
    func postsRetentionKeeps(limit: Int) -> Set<String> {
        let open = Set(log.filter { $0.isUnresolved }.map(\.postID))
        var kept = open
        for (conversation, post) in posts where post.isToOwner && post.createdAt > (ownerRead[conversation.id] ?? .distantPast) {
            kept.insert(post.id)
        }
        for member in members {
            if let latest = log.last(where: { $0.isFromOwner && $0.to == member.panelID }) { kept.insert(latest.postID) }
        }
        // The newest settled posts; a post is as new as its last message.
        var seen: Set<String> = []
        let newestFirst = log.reversed().map(\.postID).filter { !open.contains($0) && seen.insert($0).inserted }
        kept.formUnion(newestFirst.prefix(limit))
        return kept
    }
}
