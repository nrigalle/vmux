import CmuxTrace
import Foundation

/// One row of the hub's chat list: a conversation, who is in it, the last thing said, and what
/// the person has not seen yet.
struct HubConversationSummary: Identifiable, Equatable {
    let conversation: SessionLinkConversation
    /// The agents in it, in the team's order, each with its color: also the ones that left
    /// the team since, whose names stay on the conversation and on what they wrote.
    let members: [HubMember]
    /// "Everyone" for the whole team, else its agents' names.
    let title: String
    /// Whether this is the person's own line with the CEO, which the list pins first.
    let isCEOLine: Bool
    /// The last post, nil for a conversation nobody wrote in yet.
    let last: SessionLinkPost?
    /// Posts addressed to the person since they last read it.
    let unread: Int
    /// Whether agents wrote to each other in it since the person last read it.
    let hasActivity: Bool
    /// Whether it holds the whole team: the row then shows one disc for all and their count.
    let isEveryone: Bool

    var id: String { conversation.id }

    /// Characters of a sender's name a preview shows before it cuts it.
    static let previewNameLength = 16

    /// What the list says of a conversation's last post: its first line.
    static func previewLine(of post: SessionLinkPost) -> String {
        post.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    /// A sender's name as a preview shows it: cut after 16 characters, so a long name always
    /// leaves room for the message it introduces.
    static func previewName(_ name: String) -> String {
        guard name.count > previewNameLength else { return name }
        return name.prefix(previewNameLength).trimmingCharacters(in: .whitespaces) + "…"
    }
}

extension HubConversationSummary {
    /// Its agents that are still in the team: the ones the hub counts, lists and writes to.
    var currentMembers: [HubMember] {
        members.filter(\.isCurrent)
    }

    /// Current task participants, while keeping parked members in conversation history.
    var rosterMembers: [HubMember] {
        var seen = Set<UUID>()
        return currentMembers.filter { $0.member.parking == nil && seen.insert($0.id).inserted }
    }

    /// Its agents that left the team, in the team's order.
    var leavers: [HubMember] {
        members.filter { !$0.isCurrent }
    }

    /// Whether the person can write in it: every agent of it is still in the team. A
    /// conversation is the set of its agents, so one that lost a member is history.
    var takesMessages: Bool {
        !members.isEmpty && leavers.isEmpty
    }

    /// Where the person writes to the ones still there, when some of its agents left: the
    /// conversation of those that stay. Nil when none stays, or when nobody left.
    var conversationOfThoseLeft: SessionLinkConversation? {
        let current = currentMembers
        guard !leavers.isEmpty, !current.isEmpty else { return nil }
        return SessionLinkConversation(agents: Set(current.map(\.id)))
    }

    /// "Tests left the team.", "Tests and Review left the team.": why nothing more is
    /// written here. Nil while everyone of it is in the team.
    var leftSentence: String? {
        let gone = leavers
        guard !gone.isEmpty else { return nil }
        return String.localizedStringWithFormat(
            String(localized: "trace.hub.leftTheTeam", defaultValue: "%@ left the team.", bundle: .module),
            gone.map(\.member.name).formatted(.list(type: .and, width: .standard))
        )
    }
}

/// A member with the color the team gave it when it joined, and whether it is still there.
/// Built by ``HubMember/all(in:)``, the one place that reads those from the team.
struct HubMember: Identifiable, Equatable {
    let member: SessionLinkMember
    /// Its place among the identity colors, given when it joined and kept for good.
    let index: Int
    /// Whether it is still in the team.
    var isCurrent = true
    /// When it left, nil while it is in the team.
    var leftAt: Date?
    /// Whether the app started it for a member that hired it; false for a session the person
    /// linked themselves.
    var isHire = false
    /// The model and the effort the app started a hire with; nil for a session the person linked.
    var launchedModel: String?
    var launchedEffort: String?

    var id: UUID { member.panelID }

    /// What the member is doing, as the hub says it: on hold from the instant the person holds
    /// its messages, whatever its screen showed last; else what the app reads from its screen.
    /// - Parameter waits: Each member's state, as the app reads it from its screen.
    func wait(in waits: [UUID: SessionLinkWait]) -> SessionLinkWait? {
        waits[member.panelID]
    }
}

/// The line under a conversation's title.
enum HubCaption: Equatable {
    /// One agent that has no role: what it is really doing, drawn as a state (its glyph, its
    /// word, its color); nil when it sits idle at an empty prompt.
    case state(SessionLinkWait?)
    /// Words, the fullest wording first: one agent's role, or how many members a conversation
    /// has and how many work. The header shows the first wording that fits, so a narrow hub
    /// drops a detail and never cuts a word.
    case words([String])

    /// The caption as a sentence, for where it is read out or cannot be drawn.
    var text: String {
        switch self {
        case let .state(wait): HubMemberState(wait: wait).word
        case let .words(wordings): wordings.first ?? ""
        }
    }
}

/// Who is at work in a conversation, said on one line at the foot of its thread.
enum HubWorking {
    /// Most members the line names; beyond, it says how many they are.
    static let namedAtMost = 3

    /// The line's wordings, the fullest first: the members by name ("Tests is working",
    /// "Backend and Tests are working", in the system's own list wording), then how many they
    /// are, for a line too narrow for their names. More than ``namedAtMost`` are only counted;
    /// one alone is always named. Empty when nobody works.
    static func wordings(of names: [String]) -> [String] {
        guard let first = names.first else { return [] }
        guard names.count > 1 else {
            return [String.localizedStringWithFormat(String(localized: "trace.hub.isWorking", defaultValue: "%@ is working", bundle: .module), first)]
        }
        let counted = String.localizedStringWithFormat(
            String(localized: "trace.hub.membersAreWorking", defaultValue: "%lld members are working", bundle: .module),
            Int64(names.count)
        )
        guard names.count <= namedAtMost else { return [counted] }
        let named = String.localizedStringWithFormat(
            String(localized: "trace.hub.areWorking", defaultValue: "%@ are working", bundle: .module),
            names.formatted(.list(type: .and, width: .standard))
        )
        return [named, counted]
    }
}

extension HubConversationSummary {
    /// The members at work, named together on one line at the foot of the thread. None in
    /// the person's own line with one agent: nobody else could be meant there, and the screen
    /// the owner approved for the CEO's line draws no such line.
    func working(waits: [UUID: SessionLinkWait], activity: (UUID) -> HubMemberActivity? = { _ in nil }) -> [HubMember] {
        guard members.count > 1 else { return [] }
        return rosterMembers.filter {
            HubRoster.isWorking($0.member, wait: waits[$0.id], activity: activity($0.id))
        }
    }

    /// Who a message written here goes to, as the field's placeholder says it: "Alpha and
    /// Bravo" in the system's own list wording, "Everyone" for the whole team.
    var audience: String {
        isEveryone ? title : currentMembers.map(\.member.name).formatted(.list(type: .and, width: .standard))
    }

    /// The line under the conversation's title. One agent: its role, else what it is really
    /// doing, never "Idle" for an agent that is not. Several: how many are still in the team,
    /// and how many of them work. A member that left is counted nowhere.
    /// - Parameter waits: Each member's state, as the app reads it from its screen.
    func caption(waits: [UUID: SessionLinkWait], activity: (UUID) -> HubMemberActivity? = { _ in nil }) -> HubCaption {
        let current = rosterMembers
        guard !current.isEmpty else {
            // Its one agent left, or all of them did.
            return .words([String(localized: "trace.hub.noActiveMembers", defaultValue: "No active members", bundle: .module)])
        }
        if members.count == 1, let only = members.first {
            return only.member.role.isEmpty ? .state(only.wait(in: waits)) : .words([only.member.role])
        }
        let working = current.filter {
            HubRoster.isWorking($0.member, wait: waits[$0.id], activity: activity($0.id))
        }.count
        let withYou = current.count == 1
            ? String(localized: "trace.hub.oneMemberAndYou", defaultValue: "1 member and you", bundle: .module)
            : String.localizedStringWithFormat(
                String(localized: "trace.hub.membersAndYou", defaultValue: "%lld members and you", bundle: .module),
                Int64(current.count)
            )
        let alone = current.count == 1
            ? String(localized: "trace.hub.details.oneMember", defaultValue: "1 member", bundle: .module)
            : String.localizedStringWithFormat(String(localized: "trace.hub.membersCount", defaultValue: "%lld members", bundle: .module), Int64(current.count))
        guard working > 0 else { return .words([withYou, alone]) }
        let atWork = String.localizedStringWithFormat(String(localized: "trace.link.summaryWorking", defaultValue: "%lld working", bundle: .module), Int64(working))
        return .words([withYou + " · " + atWork, alone + " · " + atWork, alone])
    }
}

/// What the hub's chat list shows of one team: the person's line with the CEO, then every
/// other conversation somebody wrote in, the latest first.
struct HubHome: Equatable {
    /// The person's line with the CEO, nil until they chose one.
    let pinned: HubConversationSummary?
    /// Every other conversation somebody wrote in, the latest first.
    let conversations: [HubConversationSummary]

    /// - Parameters:
    ///   - link: The team.
    ///   - chat: Its conversations, history included (``TraceLinksModel/chat(of:)``).
    init(link: SessionLink, chat: SessionLinkChat) {
        var conversations = chat.threads.mapValues(\.conversation)
        // The CEO's line is there before anything is said in it, so the person can write first.
        let ceoLine = link.ceoConversation
        if let ceoLine { conversations[ceoLine.id] = ceoLine }
        let summaries = conversations.values.map { conversation in
            Self.summary(of: conversation, posts: chat.posts(of: conversation), in: link)
        }
        pinned = summaries.first { $0.isCEOLine }
        self.conversations = summaries.filter { !$0.isCEOLine }.sorted {
            ($0.last?.createdAt ?? .distantPast, $0.title) > ($1.last?.createdAt ?? .distantPast, $1.title)
        }
    }

    /// The summary of one conversation, also one nobody wrote in yet. A team that ended counts
    /// nothing unread: nobody waits on the person there any more.
    static func summary(of conversation: SessionLinkConversation, posts: [SessionLinkPost], in link: SessionLink) -> HubConversationSummary {
        let members = Self.members(of: conversation, in: link)
        let readThrough: Date = link.state == .ended ? .distantFuture : link.ownerRead[conversation.id] ?? .distantPast
        // Posts are oldest first: the unread ones are at the end, and only they are walked.
        let fresh = posts.reversed().prefix(while: { $0.createdAt > readThrough })
        return HubConversationSummary(
            conversation: conversation,
            members: members,
            title: title(of: conversation, members: members, in: link),
            isCEOLine: conversation == link.ceoConversation,
            last: posts.last,
            unread: fresh.filter(\.isToOwner).count,
            hasActivity: fresh.contains { $0.author != .owner && !$0.isToOwner },
            isEveryone: isEveryone(conversation, in: link)
        )
    }

    /// Whether a conversation holds the whole team as it is now, and the team is more than a
    /// pair. A member that left is not of the team: the conversation it was in with everyone
    /// is no longer "Everyone".
    static func isEveryone(_ conversation: SessionLinkConversation, in link: SessionLink) -> Bool {
        let current = HubRoster.members(in: link)
        return current.count > 2 && conversation.agents == Set(current.map(\.panelID))
    }

    /// The agents of a conversation in the team's order, each with its color: also the ones
    /// that left since.
    static func members(of conversation: SessionLinkConversation, in link: SessionLink) -> [HubMember] {
        HubMember.all(in: link).filter { conversation.agents.contains($0.id) }
    }

    /// "Everyone" for the whole team when it has more than two members, else the names.
    static func title(of conversation: SessionLinkConversation, members: [HubMember], in link: SessionLink) -> String {
        if isEveryone(conversation, in: link) {
            return String(localized: "trace.hub.everyone", defaultValue: "Everyone", bundle: .module)
        }
        return members.map(\.member.name).formatted(.list(type: .and, width: .narrow))
    }
}

/// Something that happened to the team, said in a conversation in the app's own voice, centred
/// between the messages with its time: who hired or dismissed whom, and that the person
/// accepted a report. Never a message: nothing of it is typed, delivered or counted as unread.
struct HubNotice: Identifiable, Equatable {
    /// The event's id.
    let id: String
    let at: Date
    /// "Backend hired Tests".
    let words: String

    /// What a conversation says of the team's events, oldest first. A hire and a dismissal are
    /// said wherever the member that decided it is, and wherever the member it happened to is;
    /// a removal by the person, wherever the member removed is.
    /// - Parameter events: The team's events, its history's included (``SessionLinkChat/events``).
    static func all(of conversation: SessionLinkConversation, events entries: [SessionLinkMessage], in link: SessionLink) -> [HubNotice] {
        let events = HubEvent.all(of: entries)
        guard !events.isEmpty else { return [] }
        // Every member the team ever had: one that left is still named.
        let names = Dictionary(link.members.map { ($0.panelID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let agents = conversation.agents
        return events.compactMap { event in
            let words: String
            switch event.kind {
            case let .hired(member, by):
                guard agents.contains(by) || agents.contains(member), let hirer = names[by], let hire = names[member] else { return nil }
                words = String.localizedStringWithFormat(String(localized: "trace.hub.event.hired", defaultValue: "%1$@ hired %2$@", bundle: .module), hirer, hire)
            case let .dismissed(member, by?):
                guard agents.contains(by) || agents.contains(member), let actor = names[by], let gone = names[member] else { return nil }
                words = String.localizedStringWithFormat(String(localized: "trace.hub.event.dismissed", defaultValue: "%1$@ dismissed %2$@", bundle: .module), actor, gone)
            case let .dismissed(member, nil):
                guard agents.contains(member), let gone = names[member] else { return nil }
                words = String.localizedStringWithFormat(String(localized: "trace.hub.event.removed", defaultValue: "You removed %@ from the team", bundle: .module), gone)
            case let .stepEnded(by):
                // Ending a branch requests retirement; cleanup confirms each member separately.
                guard agents.contains(by), let seat = names[by] else { return nil }
                words = String.localizedStringWithFormat(
                    String(localized: "trace.hub.event.stepEnded", defaultValue: "%@ ended the step", bundle: .module), seat
                )
            }
            return HubNotice(id: event.id, at: event.at, words: words)
        }
    }

    /// The notice as its line reads: its words, then its time. "Backend hired Tests · 13:58".
    /// - Parameter time: The time, already written the way the thread writes its times.
    static func line(_ words: String, time: String) -> String {
        words + " · " + time
    }
}

/// How far a post's delivery went, for its recipients as a whole: submitted, queued or dropped.
struct HubDelivery: Equatable {
    enum Progress: Equatable {
        case quiet, sent, sending, notSent
        case partly(sent: Int, total: Int)
    }
    let total: Int
    let sent: Int
    let open: [SessionLinkMessage]
    let dropped: [SessionLinkMessage]
    let progress: Progress

    /// Counts sent and queued messages. An agent's post sent to all stays quiet: the normal
    /// case says nothing.
    init(post: SessionLinkPost) {
        let deliveries = post.deliveries
        total = deliveries.count
        sent = deliveries.filter { if case .sent = $0.state { true } else { false } }.count
        dropped = deliveries.filter { if case .cancelled = $0.state { true } else { false } }
        open = deliveries.filter { $0.isUnresolved }
        if sent == total {
            progress = post.author == .owner && total > 0 ? .sent : .quiet
        } else if sent > 0 {
            progress = .partly(sent: sent, total: total)
        } else {
            progress = open.isEmpty ? .notSent : .sending
        }
    }
}

/// One recipient of a post, as its Message info lists it: the delivery with its own state, and
/// the member it went to.
struct HubRecipient: Identifiable, Equatable {
    let message: SessionLinkMessage
    /// The member it went to, with its color, also once it left the team; nil for a terminal
    /// the team never held.
    let member: HubMember?

    var id: String { message.id }

    /// Every recipient of a post, in the order it was sent to them.
    static func all(of post: SessionLinkPost, in link: SessionLink) -> [HubRecipient] {
        let team = HubMember.all(in: link)
        return post.deliveries.map { message in
            HubRecipient(message: message, member: team.first { $0.id == message.to })
        }
    }
}
