public import Foundation

/// One entry of a link's history: an introduction from the app or a message between members,
/// with how far its delivery went, or something that happened to the team.
public struct SessionLinkMessage: Sendable, Hashable, Identifiable, Codable {
    /// What an entry is: why the app wrote into a member's session, or, for an event, that it
    /// wrote into none.
    public enum Kind: String, Sendable, Hashable, Codable {
        /// The link's introduction, sent once to each member when the link starts.
        case introduction
        /// A message a member sent to another.
        case message
        /// A note from the app to a member, outside the conversation: how messages read from now on.
        case notice
        /// A message the person wrote in the hub for a member.
        case ownerMessage
        /// Something that happened to the team (a hire, a removal, a step's end), kept
        /// for the hub alone and typed into no session; see ``SessionLinkEvent``.
        case event
    }

    /// Delivery records the provider outcome without replaying interrupted attempts.
    public enum State: Sendable, Hashable, Codable {
        /// Waiting for the team to run, its member to be present or an earlier attempt to finish.
        case queued
        /// Saved before dispatch; restore must reconcile the provider record without replay.
        case attempted(at: Date)
        /// The delivery path established its receipt.
        case sent(at: Date)
        /// Dropped; the reason says why.
        case cancelled(reason: String)

        private enum CodingKeys: String, CodingKey {
            case queued, attempted, sent, cancelled, submitted, received, typedNotSubmitted, submissionUnconfirmed, unconfirmed, sentChanged
        }
        private enum Fields: String, CodingKey { case at, reason }

        /// Reads retired delivery states as sent without replaying them.
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard let key = values.allKeys.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Missing delivery state."))
            }
            let fields = try values.nestedContainer(keyedBy: Fields.self, forKey: key)
            switch key {
            case .queued: self = .queued
            case .attempted: self = .attempted(at: try fields.decode(Date.self, forKey: .at))
            case .cancelled:
                let reason = try fields.decode(String.self, forKey: .reason)
                self = reason == "It was changed in the prompt, then sent from there." ? .sent(at: .distantPast) : .cancelled(reason: reason)
            case .sent, .submitted, .received:
                self = .sent(at: try fields.decode(Date.self, forKey: .at))
            case .typedNotSubmitted, .submissionUnconfirmed, .unconfirmed, .sentChanged:
                self = .sent(at: try fields.decodeIfPresent(Date.self, forKey: .at) ?? .distantPast)
            }
        }

        /// Writes only the four current delivery states.
        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .queued: _ = values.nestedContainer(keyedBy: Fields.self, forKey: .queued)
            case let .attempted(at):
                var fields = values.nestedContainer(keyedBy: Fields.self, forKey: .attempted)
                try fields.encode(at, forKey: .at)
            case let .sent(at):
                var fields = values.nestedContainer(keyedBy: Fields.self, forKey: .sent)
                try fields.encode(at, forKey: .at)
            case let .cancelled(reason):
                var fields = values.nestedContainer(keyedBy: Fields.self, forKey: .cancelled)
                try fields.encode(reason, forKey: .reason)
            }
        }
    }

    /// Internal identity for delivery and saving.
    public let id: String
    public let kind: Kind
    /// The sending member; nil for app texts and the person's messages.
    public internal(set) var from: UUID?
    /// The receiving member's terminal, or ``SessionLink/ownerID`` for the person.
    public internal(set) var to: UUID
    /// The text as the sender wrote it.
    public let text: String
    public let createdAt: Date
    public var state: State
    /// The send it belongs to. One send to several recipients makes one message each, with its
    /// own reference, all carrying the same post: the hub shows them as one.
    public let postID: String
    /// Everyone its post went to, the person included as ``SessionLink/ownerID``, fixed when it
    /// was sent: who a post was for never depends on which of its messages are still stored.
    /// Nil for a message saved before this was kept.
    public internal(set) var audience: [UUID]?
    /// The text saved with the attempt for history. Nil until delivery starts.
    public var typedText: String?
    public internal(set) var event: SessionLinkEvent?
    /// The `cmux tell` it came from (`send_id`): one per invocation, carried again by that
    /// invocation's own transport retries, which then get the messages it queued the first time
    /// (``SessionLink/send(from:to:text:now:makeID:sendID:)``). Nil for the app's texts, the
    /// person's messages and an older build's.
    public internal(set) var sendID: String?

    public init(
        id: String, kind: Kind, from: UUID?, to: UUID, text: String, createdAt: Date, state: State = .queued,
        postID: String? = nil, audience: [UUID]? = nil, event: SessionLinkEvent? = nil, sendID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.from = from
        self.to = to
        self.text = text
        self.createdAt = createdAt
        self.state = state
        self.postID = postID ?? id
        self.audience = audience
        self.event = event
        self.sendID = sendID
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, from, to, text, createdAt, state, postID, audience, typedText, event, sendID
        case legacyRulesVersion = "rulesVersion"
        case legacyWorkingRulesVersion = "workingRulesVersion"
    }

    /// Reads a message, also one saved before sends were grouped: it is then a send of its own.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        from = try container.decodeIfPresent(UUID.self, forKey: .from)
        to = try container.decode(UUID.self, forKey: .to)
        text = try container.decode(String.self, forKey: .text)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        // A state an earlier build saved and nothing produces any more reads as sent (item 63).
        state = Self.settled(try container.decode(State.self, forKey: .state), to: to, createdAt: createdAt)
        postID = try container.decodeIfPresent(String.self, forKey: .postID) ?? id
        audience = try container.decodeIfPresent([UUID].self, forKey: .audience)
        typedText = try container.decodeIfPresent(String.self, forKey: .typedText)
        if kind == .notice || kind == .introduction, state == .queued,
           container.contains(.legacyRulesVersion) || container.contains(.legacyWorkingRulesVersion) || text.contains("The team’s rules") || text.contains("The team's rules") {
            state = .cancelled(reason: "Retired rules notice; never typed.")
        }
        // An event of an earlier layout this build no longer has (an accepted report) is not read.
        event = try? container.decodeIfPresent(SessionLinkEvent.self, forKey: .event)
        sendID = try container.decodeIfPresent(String.self, forKey: .sendID)
    }

    /// Writes message facts without retired rule credits or outward approval fields.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(text, forKey: .text)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(state, forKey: .state)
        try c.encode(postID, forKey: .postID)
        try c.encodeIfPresent(audience, forKey: .audience)
        try c.encodeIfPresent(typedText, forKey: .typedText)
        try c.encodeIfPresent(event, forKey: .event)
        try c.encodeIfPresent(sendID, forKey: .sendID)
    }

    /// Whether delivery still has to happen.
    public var isPending: Bool {
        if case .queued = state { return true }
        return false
    }

    /// When it was sent; nil while it waits or was cancelled.
    public var sentAt: Date? {
        switch state {
        case let .sent(at): at
        default: nil
        }
    }

    /// Settles an interrupted attempt or a retired state without typing it again.
    static func settled(_ state: State, to recipient: UUID, createdAt: Date) -> State {
        switch state {
        case .attempted: state
        case .sent(at: .distantPast): .sent(at: createdAt)
        default: state
        }
    }

    /// Whether the app wrote it, not a member or the person for someone: a member's
    /// introduction, a notice, or an event of the team's history. None of them is conversation:
    /// no post, nothing to read, nothing counted as a message.
    public var isFromApp: Bool {
        kind == .introduction || kind == .notice || kind == .event
    }

    /// Whether the person wrote it in the hub.
    public var isFromOwner: Bool {
        kind == .ownerMessage
    }

    /// Whether it is addressed to the person: it shows in the hub and is typed nowhere.
    public var isToOwner: Bool {
        to == SessionLink.ownerID
    }

    /// Whether the person is among the recipients of its post: the message is for them, or the
    /// audience fixed at the send holds them. Every message of such a post says so, since a
    /// post saved before audiences were kept is for the person alone.
    var isForOwner: Bool {
        isToOwner || audience?.contains(SessionLink.ownerID) == true
    }

    /// Whether the message is still on its way: waiting, or being typed. Such a message is
    /// saved whatever its age.
    public var isUnresolved: Bool {
        switch state {
        case .queued, .attempted: true
        default: false
        }
    }

    /// Whether the message was cancelled: it never reached its recipient.
    var isCancelled: Bool {
        if case .cancelled = state { return true }
        return false
    }
}

