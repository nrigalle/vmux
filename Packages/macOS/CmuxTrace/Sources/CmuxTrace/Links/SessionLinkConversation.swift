public import Foundation

/// A conversation of a link: the set of agents that take part in it. The person owns the team
/// and is in every conversation by right, so they are never part of what tells one from another:
/// what they write to Alpha and Bravo joins what Alpha and Bravo write to each other.
///
/// A conversation of one agent is the person's own line with it; the CEO's is the one the hub
/// pins first.
public struct SessionLinkConversation: Sendable, Hashable, Identifiable {
    /// The agents' terminals.
    public let agents: Set<UUID>

    /// Creates the conversation of some agents.
    public init(agents: Set<UUID>) {
        self.agents = agents
    }

    /// A stable name for it, the same whatever order the agents came in: where read marks and
    /// the hub's selection are kept.
    public var id: String {
        agents.map(\.uuidString).sorted().joined(separator: "+")
    }
}

/// One thing said in a conversation: a message with every recipient it went to.
public struct SessionLinkPost: Sendable, Hashable, Identifiable {
    /// Who wrote it.
    public enum Author: Sendable, Hashable {
        case member(UUID)
        /// The person, from the hub.
        case owner
    }

    /// The send's id.
    public let id: String
    public let author: Author
    public let text: String
    public let createdAt: Date
    /// One message per member it went to, each with its delivery state; empty when it was for
    /// the person alone.
    public let deliveries: [SessionLinkMessage]
    /// Whether the person is one of its recipients.
    public let isToOwner: Bool
    /// Whether it is a hire's brief: the introduction the app typed for a member another member
    /// hired, shown as the hirer's message in their conversation (plan point 6).
    public let isBrief: Bool

    init(id: String, author: Author, text: String, createdAt: Date, deliveries: [SessionLinkMessage], isToOwner: Bool, isBrief: Bool = false) {
        self.id = id
        self.author = author
        self.text = text
        self.createdAt = createdAt
        self.deliveries = deliveries
        self.isToOwner = isToOwner
        self.isBrief = isBrief
    }
}

extension SessionLink {
    /// Every post of the link, oldest first, with the conversation each belongs to. The app's own
    /// texts (introductions, notices) are not conversation.
    public var posts: [(conversation: SessionLinkConversation, post: SessionLinkPost)] {
        Self.posts(of: log, briefs: [:])
    }

    /// The posts of some log entries, in their order, with their conversations.
    /// - Parameter briefs: The hirer of each hire, by the hire's terminal: an introduction to
    ///   one of them is that hirer's post in their conversation. Every other text of the app
    ///   is left out.
    static func posts(of log: [SessionLinkMessage], briefs: [UUID: UUID]) -> [(conversation: SessionLinkConversation, post: SessionLinkPost)] {
        var order: [String] = []
        var grouped: [String: [SessionLinkMessage]] = [:]
        var briefPosts: [String: (conversation: SessionLinkConversation, post: SessionLinkPost)] = [:]
        for message in log {
            if message.kind == .introduction, let hirer = briefs[message.to] {
                // One introduction is one brief: it never shares a post with anything else.
                let post = SessionLinkPost(
                    id: message.id, author: .member(hirer), text: message.text, createdAt: message.createdAt,
                    deliveries: [message], isToOwner: false, isBrief: true
                )
                order.append(message.id)
                briefPosts[message.id] = (SessionLinkConversation(agents: [hirer, message.to]), post)
                continue
            }
            guard !message.isFromApp else { continue }
            if grouped[message.postID] == nil { order.append(message.postID) }
            grouped[message.postID, default: []].append(message)
        }
        return order.compactMap { postID in
            if let brief = briefPosts[postID] { return brief }
            guard let messages = grouped[postID], let first = messages.first else { return nil }
            let author: SessionLinkPost.Author = first.from.map(SessionLinkPost.Author.member) ?? .owner
            // Who the post was for is what was fixed when it was sent; for one saved before
            // that was kept, the messages of it that are still here.
            let audience = first.audience ?? messages.map(\.to)
            var agents = Set(audience.filter { $0 != Self.ownerID })
            if case let .member(panelID) = author { agents.insert(panelID) }
            let post = SessionLinkPost(
                id: postID,
                author: author,
                text: first.text,
                createdAt: first.createdAt,
                deliveries: messages.filter { !$0.isToOwner },
                isToOwner: audience.contains(Self.ownerID)
            )
            return (SessionLinkConversation(agents: agents), post)
        }
    }

    /// The posts addressed to the person that they have not read yet, over every conversation,
    /// oldest first: the ones newer than the read mark of their conversation. They are saved
    /// whatever their age.
    var unreadPostsForOwner: [SessionLinkPost] {
        unreadPosts(among: log.filter(\.isForOwner))
    }

    /// The unread posts among the messages that have the person among their recipients.
    /// - Parameter forOwner: Every message of the log for which ``SessionLinkMessage/isForOwner``
    ///   holds, in the log's order. Posts are built from these alone, which is little of a
    ///   long log: saving asks for this at every change.
    func unreadPosts(among forOwner: [SessionLinkMessage]) -> [SessionLinkPost] {
        guard !forOwner.isEmpty else { return [] }
        var candidates = self
        candidates.log = forOwner
        return candidates.posts.filter { $0.post.isToOwner && $0.post.createdAt > (ownerRead[$0.conversation.id] ?? .distantPast) }.map(\.post)
    }

    /// How many posts addressed to the person they have not read yet, over every conversation.
    public var unreadForOwner: Int {
        unreadPostsForOwner.count
    }

    /// The person's own line with the CEO, nil until they chose one.
    public var ceoConversation: SessionLinkConversation? {
        ceo.flatMap { panelID in currentMember(inPanel: panelID).map { _ in SessionLinkConversation(agents: [panelID]) } }
    }

    /// Records that the person read a conversation up to `date`.
    public mutating func markRead(_ conversation: SessionLinkConversation, at date: Date) {
        ownerRead[conversation.id] = date
    }

    /// Names the member that reports to the person, or nobody with nil. The CTO is not made
    /// CEO here: one member holds one seat at most.
    public mutating func setCEO(_ panelID: UUID?) {
        guard panelID == nil || (currentMember(inPanel: panelID!) != nil && panelID != seated(cto)) else { return }
        ceo = panelID
        if let panelID, let index = members.firstIndex(where: { $0.panelID == panelID }) { members[index].rank = .ceo }
    }

    /// Names the member that runs the technical leads, or nobody with nil. Nothing is told: see
    /// ``chooseCTO(_:now:makeID:hiringRule:)`` for the person's act. The CEO is not made CTO here.
    public mutating func setCTO(_ panelID: UUID?) {
        guard panelID == nil || (currentMember(inPanel: panelID!) != nil && panelID != seated(ceo)) else { return }
        cto = panelID
        if let panelID, let index = members.firstIndex(where: { $0.panelID == panelID }) { members[index].rank = .cto }
    }

    /// The seat a member holds now, nil for none: a seat's member must be in the team.
    /// The member in a seat while it is in the team, nil for an empty seat.
    public func holder(of seat: SessionLinkSeat) -> UUID? {
        seated(seat == .ceo ? ceo : cto)
    }

    public func seat(of panelID: UUID) -> SessionLinkSeat? {
        if panelID == seated(ceo) { return .ceo }
        if panelID == seated(cto) { return .cto }
        return nil
    }

    /// A seat's member while it is in the team, nil otherwise.
    func seated(_ panelID: UUID?) -> UUID? {
        panelID.flatMap { currentMember(inPanel: $0)?.panelID }
    }
}

/// A team's conversations with every post each holds, its history included: built once per
/// change of the team (``TraceLinksModel/chat(of:)``), so the hub reads one conversation
/// instead of regrouping the whole log at every draw.
public struct SessionLinkChat: Sendable {
    /// One conversation and its posts, oldest first.
    public struct Thread: Sendable {
        public let conversation: SessionLinkConversation
        public internal(set) var posts: [SessionLinkPost]
    }

    /// Every conversation somebody wrote in, by its id.
    public let threads: [String: Thread]
    /// What happened to the team (hires, removals, step ends), oldest first, older events from
    /// its history included.
    public let events: [SessionLinkMessage]

    /// An empty chat: a team nobody knows.
    public init() {
        threads = [:]
        events = []
    }

    /// Builds a team's chat.
    /// - Parameters:
    ///   - link: The team as it is now.
    ///   - earlier: Entries of its history file; the ones its log also holds are left out, the
    ///     log's version being the newer.
    public init(link: SessionLink, earlier: [SessionLinkMessage] = []) {
        // Entries written before a member moved name its old pane: read them under its new one.
        let moved = link.movedPanels
        let swap = { (id: UUID) -> UUID in moved[id] ?? id }
        let log = moved.isEmpty
            ? Self.merged(earlier: earlier, log: link.log)
            : Self.merged(earlier: earlier.map { $0.movingPanels(swap) }, log: link.log.map { $0.movingPanels(swap) })
        var hirers: [UUID: UUID] = [:]
        var events: [SessionLinkMessage] = []
        for message in log where message.kind == .event {
            events.append(message)
            if case let .hired(member, by)? = message.event { hirers[member] = by }
        }
        // A hire whose event is gone still has the member that hired it as its supervisor.
        for member in link.members where member.isHire && hirers[member.panelID] == nil {
            if let supervisor = member.supervisor { hirers[member.panelID] = supervisor }
        }
        var threads: [String: Thread] = [:]
        for (conversation, post) in SessionLink.posts(of: log, briefs: hirers) {
            threads[conversation.id, default: Thread(conversation: conversation, posts: [])].posts.append(post)
        }
        self.threads = threads
        self.events = events
    }

    /// The posts of a conversation, oldest first; none for one nobody wrote in.
    public func posts(of conversation: SessionLinkConversation) -> [SessionLinkPost] {
        threads[conversation.id]?.posts ?? []
    }

    /// The history's entries the log does not hold, and the log, in time order; entries of one
    /// moment keep the history's first, then their own order. Both are in time order already in
    /// the app (the history file is read sorted, the log is written as things happen), so they
    /// are merged in one pass; either one out of order is sorted first.
    static func merged(earlier: [SessionLinkMessage], log: [SessionLinkMessage]) -> [SessionLinkMessage] {
        guard !earlier.isEmpty else { return log }
        let known = Set(log.map(\.id))
        let older = inTimeOrder(earlier.filter { !known.contains($0.id) })
        guard !older.isEmpty else { return log }
        let newer = inTimeOrder(log)
        var merged: [SessionLinkMessage] = []
        merged.reserveCapacity(older.count + newer.count)
        var olderIndex = older.startIndex
        var newerIndex = newer.startIndex
        while olderIndex < older.endIndex, newerIndex < newer.endIndex {
            if older[olderIndex].createdAt <= newer[newerIndex].createdAt {
                merged.append(older[olderIndex])
                olderIndex += 1
            } else {
                merged.append(newer[newerIndex])
                newerIndex += 1
            }
        }
        merged += older[olderIndex...]
        merged += newer[newerIndex...]
        return merged
    }

    /// Entries in time order, stable; the same array when they are in order already.
    static func inTimeOrder(_ entries: [SessionLinkMessage]) -> [SessionLinkMessage] {
        guard !zip(entries, entries.dropFirst()).allSatisfy({ $0.createdAt <= $1.createdAt }) else { return entries }
        return entries.enumerated().sorted { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }.map(\.element)
    }
}
