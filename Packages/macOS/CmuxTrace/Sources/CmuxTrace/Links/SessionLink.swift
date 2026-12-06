public import Foundation

/// Agent sessions of one workspace with shared routing rights and a durable delivery queue.
/// Provider adapters establish delivery outcomes; the log keeps the original sender and ids.
///
/// Nothing caps how many messages members exchange; the person pauses a link when they want it
/// quiet.
public struct SessionLink: Sendable, Hashable, Identifiable, Codable {
    /// Whether messages flow.
    public enum State: Sendable, Hashable, Codable {
        case active
        /// Deliveries wait; the reason says why (the person paused it, an old message limit, a
        /// closed terminal).
        case paused(reason: PauseReason)
        /// Queued messages were dropped and members can no longer message each other.
        case ended
    }

    /// Why a link paused.
    public enum PauseReason: String, Sendable, Hashable, Codable {
        case byPerson
        /// From when links had a message limit: only read from links saved then, which resume.
        case messageLimit
        case memberClosed
    }

    public let id: UUID
    public let workspaceID: UUID
    /// Every member the team ever had, in the order they joined: the ones in it now
    /// (``currentMembers``) and the ones that left, kept so that what they wrote keeps its
    /// name and its color.
    public var members: [SessionLinkMember]
    /// Purpose every member reads, empty when only roles apply.
    public var brief: String
    public var state: State
    /// Every introduction and message, oldest first.
    public var log: [SessionLinkMessage]
    public let createdAt: Date
    /// The member that reports to the person, nil until they choose one.
    public var ceo: UUID?
    /// The member that runs the technical leads, beside the CEO: the other seat of the board,
    /// nil until the person chooses one. Nobody is made CTO by guessing.
    public var cto: UUID?
    /// The team's pauses, oldest first, with their resumes: delivery stopped, never a decision.
    public var pauses: [SessionLinkPause]
    /// The team's short project name, its sessions' titles start with (wave L, layout 9), see
    /// ``SessionLinkProjectName``. Nil for a team an earlier build saved, until it is given one;
    /// renaming the workspace never changes it.
    public var projectName: String?
    /// Step hire records, oldest first, including declarations saved by earlier builds.
    /// When the person last read each conversation, by its key (see ``SessionLinkConversation``).
    public var ownerRead: [String: Date]
    /// Hires that were accepted and are not members yet, oldest first: written down before
    /// anything is opened for them, see ``SessionLinkPendingHire``.
    public var pendingHires: [SessionLinkPendingHire]
    /// What the team's hires may start with, at most: the person's choice.
    public var hirePermissions: SessionLinkHirePermissions
    /// Hires that failed and are no longer shown: the person cleared their row, a new hire took
    /// their name, or newer failures pushed them out. They hold nothing, neither a place nor a
    /// name nor a color. They are kept for the request that asked for each: a request that was
    /// accepted once stays used, so sent again late it starts nothing and is told how it ended.
    /// Oldest first; only the newest ``putAwayHiresKept`` are kept.
    public var putAwayHires: [SessionLinkPendingHire]
    /// Each pane a member left for a new one when it was brought back, mapped to the pane it is
    /// in (``moveMember(_:to:resuming:)``). The log follows a move at once; the history file keeps
    /// the old pane in its earlier lines, so a chat built from it reads them through this map.
    /// Empty for a team nobody moved.
    public var movedPanels: [UUID: UUID]
    /// Stands for the person where a message names its recipient: such a message shows in the
    /// hub and is typed into no terminal. No terminal can have this id.
    public static let ownerID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    /// The name a member addresses the person by.
    public static let ownerAddress = "@owner"

    /// Creates a link.
    /// - Parameters:
    ///   - members: Its first members. Each gets its place in the list as its identity color,
    ///     unless colors were given with them.
    ///   - hirePermissions: What the team's hires may start with, at most.
    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        members: [SessionLinkMember],
        brief: String,
        createdAt: Date,
        hirePermissions: SessionLinkHirePermissions = .withoutAsking
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.members = members
        // Colors left at their default were not chosen: each member takes its place.
        if members.allSatisfy({ $0.colorIndex == 0 }) {
            for index in members.indices { self.members[index].colorIndex = index }
        }
        self.brief = brief
        state = .active
        log = []
        self.createdAt = createdAt
        ceo = nil
        cto = nil
        pauses = []
        projectName = nil
        ownerRead = [:]
        pendingHires = []
        self.hirePermissions = hirePermissions
        putAwayHires = []
        movedPanels = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case id, workspaceID, members, brief, state, log, createdAt, ceo, cto, ownerRead, pendingHires, launchMode, putAwayHires
        // Unknown keys, including saved provider-stop notices, are ignored during decoding.
        case pauses, projectName, movedPanels
    }

    /// Whether a saved member came with a color: all that is read of it here.
    private struct SavedColor: Decodable {
        let colorIndex: Int?
    }

    /// Reads a link, also one saved before it had a CEO, read marks, colors, hires or used requests.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        workspaceID = try container.decode(UUID.self, forKey: .workspaceID)
        members = try container.decode([SessionLinkMember].self, forKey: .members)
        // A member saved before colors were kept gets its place in the list, which is the
        // color the hub drew it in then.
        let saved = try container.decode([SavedColor].self, forKey: .members)
        for index in members.indices where saved[index].colorIndex == nil { members[index].colorIndex = index }
        brief = try container.decode(String.self, forKey: .brief)
        state = try container.decode(State.self, forKey: .state)
        log = try container.decode([SessionLinkMessage].self, forKey: .log)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        ceo = try container.decodeIfPresent(UUID.self, forKey: .ceo)
        cto = try container.decodeIfPresent(UUID.self, forKey: .cto)
        for index in members.indices {
            if members[index].panelID == ceo { members[index].rank = .ceo }
            else if members[index].panelID == cto { members[index].rank = .cto }
        }
        ownerRead = try container.decodeIfPresent([String: Date].self, forKey: .ownerRead) ?? [:]
        pendingHires = try container.decodeIfPresent([SessionLinkPendingHire].self, forKey: .pendingHires) ?? []
        let savedMode = try container.decodeIfPresent(String.self, forKey: .launchMode)
        hirePermissions = savedMode.flatMap(SessionLinkHirePermissions.init(rawValue:))
            ?? (members.contains { $0.rights == .withoutAsking } || !members.contains { $0.rights != nil } ? .withoutAsking : .askFirst)
        putAwayHires = try container.decodeIfPresent([SessionLinkPendingHire].self, forKey: .putAwayHires) ?? []
        pauses = try container.decodeIfPresent([SessionLinkPause].self, forKey: .pauses) ?? []
        projectName = try container.decodeIfPresent(String.self, forKey: .projectName)
        movedPanels = try container.decodeIfPresent([UUID: UUID].self, forKey: .movedPanels) ?? [:]
    }

    /// Writes a link. What a later wave added is written once it holds something.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(workspaceID, forKey: .workspaceID)
        try container.encode(members, forKey: .members)
        try container.encode(brief, forKey: .brief)
        try container.encode(state, forKey: .state)
        try container.encode(log, forKey: .log)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(ceo, forKey: .ceo)
        try container.encodeIfPresent(cto, forKey: .cto)
        try container.encode(ownerRead, forKey: .ownerRead)
        try container.encode(pendingHires, forKey: .pendingHires)
        try container.encode(hirePermissions, forKey: .launchMode)
        try container.encode(putAwayHires, forKey: .putAwayHires)
        if !pauses.isEmpty { try container.encode(pauses, forKey: .pauses) }
        try container.encodeIfPresent(projectName, forKey: .projectName)
        if !movedPanels.isEmpty { try container.encode(movedPanels, forKey: .movedPanels) }
    }

    /// The members in the team now, in the order they joined.
    public var currentMembers: [SessionLinkMember] {
        members.filter(\.isCurrent)
    }

    /// The member that runs or ran in `panelID`, in the team now or not: what it wrote keeps
    /// its name. To ask who is in the team, use ``currentMember(inPanel:)``.
    public func member(inPanel panelID: UUID) -> SessionLinkMember? {
        members.first { $0.panelID == panelID }
    }

    /// The member in the team now that runs in `panelID`.
    public func currentMember(inPanel panelID: UUID) -> SessionLinkMember? {
        members.first { $0.panelID == panelID && $0.isCurrent }
    }

    /// The member in the team now a name refers to: exact name first, then ignoring case and
    /// surrounding spaces. A member that left is no longer reached by its name.
    public func member(named name: String) -> SessionLinkMember? {
        Self.member(named: name, among: currentMembers)
    }

    /// The member that left a name refers to, the last one that did: what tells "it has left"
    /// from "nobody is called that".
    func formerMember(named name: String) -> SessionLinkMember? {
        Self.member(named: name, among: members.filter { !$0.isCurrent }.reversed())
    }

    private static func member(named name: String, among members: [SessionLinkMember]) -> SessionLinkMember? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return members.first { $0.name == wanted }
            ?? members.first { $0.name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// The identity color for whoever joins now: one no member in the team has while there is
    /// one, and among those one no member ever had, so a color is not given again while another
    /// is free. Hires being started hold theirs.
    func nextColorIndex() -> Int {
        var current = [Int](repeating: 0, count: Self.memberColorCount)
        var ever = current
        func slot(_ colorIndex: Int) -> Int { ((colorIndex % Self.memberColorCount) + Self.memberColorCount) % Self.memberColorCount }
        for member in members {
            ever[slot(member.colorIndex)] += 1
            if member.isCurrent { current[slot(member.colorIndex)] += 1 }
        }
        for pending in pendingHires where !pending.isFailed {
            ever[slot(pending.colorIndex)] += 1
            current[slot(pending.colorIndex)] += 1
        }
        return (0..<Self.memberColorCount).min { (current[$0], ever[$0], $0) < (current[$1], ever[$1], $1) } ?? 0
    }

    /// Whether the link delivers now.
    public var isActive: Bool {
        state == .active
    }
}

/// A pause of a team's deliveries: why, when, and when it resumed. It decides nothing on the plan.
public struct SessionLinkPause: Sendable, Hashable, Codable {
    public let reason: SessionLink.PauseReason
    public let pausedAt: Date
    /// Nil while the team is still paused.
    public var resumedAt: Date?

    /// Creates a pause.
    public init(reason: SessionLink.PauseReason, pausedAt: Date, resumedAt: Date? = nil) {
        self.reason = reason
        self.pausedAt = pausedAt
        self.resumedAt = resumedAt
    }
}
