public import Foundation

/// Delivery state of one agent message. A message only moves forward through
/// these states: queued, then delivered, then read. A queued message that
/// can no longer be delivered moves to failed instead, which is final.
public enum AgentMessageDeliveryState: String, Codable, Sendable, CaseIterable {
    /// Stored by cmux and not yet handed to the recipient agent.
    case queued
    /// Handed to the recipient agent through one of its hooks.
    case delivered
    /// The recipient finished a turn after delivery, or a human opened it.
    case read
    /// Never delivered: messages were turned off for the recipient while the
    /// message waited. ``AgentMessage/failureReason`` says why.
    case failed

    fileprivate var rank: Int {
        switch self {
        case .queued: return 0
        case .delivered: return 1
        case .read: return 2
        case .failed: return 3
        }
    }

    /// True when moving from `self` to `next` goes forward. Only a queued
    /// message can fail: one already shown to its agent stays delivered or read.
    public func canAdvance(to next: AgentMessageDeliveryState) -> Bool {
        if next == .failed { return self == .queued }
        return next.rank > rank
    }
}

/// One message from an agent (or a person) to the agent running in a cmux
/// surface. Messages reach the recipient through its agent hooks, never through
/// the terminal's keystroke stream, so they cannot land in a human's draft.
///
/// `senderName` and `body` are chosen by the sender and are untrusted. The
/// sender surface and workspace are recorded by cmux from the sending CLI's
/// environment and are kept separate so UIs can tell the two apart.
public struct AgentMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    /// Groups a conversation. A new message starts its own thread; a reply
    /// inherits the thread of the message it answers.
    public let threadId: String
    public let senderName: String
    public let senderSurfaceId: String?
    public let senderWorkspaceId: String?
    public let recipientSurfaceId: String
    public let recipientWorkspaceId: String?
    public let body: String
    public let createdAt: Date
    public let inReplyTo: String?
    public internal(set) var state: AgentMessageDeliveryState
    public internal(set) var deliveredAt: Date?
    /// Which delivery path handed the message over, for example
    /// `claude.wake` or `codex.prompt-submit`.
    public internal(set) var deliveredVia: String?
    public internal(set) var readAt: Date?
    /// Set when the message failed: an ``AgentMessageBlock/reason`` code, or
    /// ``AgentMessage/coalescedReason`` when a newer message took its body.
    public internal(set) var failureReason: String?
    /// Team fields (Vmux team orders, 6 Dec 2026). Optional strings, so a
    /// journal written by an older binary loads (they read as nil) and an
    /// older binary reads a newer journal (it skips keys it doesn't know).
    /// No enum: a kind an older binary has never seen can't fail a decode.
    /// `kind` is a team message kind (``AgentMessageTeamKind``), nil for a
    /// plain agent message.
    public let kind: String?
    /// The team the message belongs to: its folder, absolute.
    public let team: String?
    /// Queued messages to one recipient that share this key are merged into
    /// one under the store's lock (``AgentMessageStore/append(_:)``).
    public let coalesceKey: String?

    /// Failure reason of a queued message whose body moved into a newer
    /// message with the same coalesce key. It was never shown to its agent.
    public static let coalescedReason = "coalesced"

    public init(
        id: String,
        threadId: String,
        senderName: String,
        senderSurfaceId: String?,
        senderWorkspaceId: String?,
        recipientSurfaceId: String,
        recipientWorkspaceId: String?,
        body: String,
        createdAt: Date,
        inReplyTo: String?,
        state: AgentMessageDeliveryState = .queued,
        deliveredAt: Date? = nil,
        deliveredVia: String? = nil,
        readAt: Date? = nil,
        failureReason: String? = nil,
        kind: String? = nil,
        team: String? = nil,
        coalesceKey: String? = nil
    ) {
        self.id = id
        self.threadId = threadId
        self.senderName = senderName
        self.senderSurfaceId = senderSurfaceId
        self.senderWorkspaceId = senderWorkspaceId
        self.recipientSurfaceId = recipientSurfaceId
        self.recipientWorkspaceId = recipientWorkspaceId
        self.body = body
        self.createdAt = createdAt
        self.inReplyTo = inReplyTo
        self.state = state
        self.deliveredAt = deliveredAt
        self.deliveredVia = deliveredVia
        self.readAt = readAt
        self.failureReason = failureReason
        self.kind = kind
        self.team = team
        self.coalesceKey = coalesceKey
    }

    /// True for a team order whose sender cmux checked: the app stores the
    /// kinds `order` and `stop` only after it resolved the sender's pane to
    /// the recipient's parent or lead; any other sender's kind is `note`.
    public var isCheckedTeamOrder: Bool {
        kind == AgentMessageTeamKind.order || kind == AgentMessageTeamKind.stop
    }
}

/// The kinds of a team message (DESIGN.md §1 MCP `team_send`), as plain
/// strings: the journal stores them in ``AgentMessage/kind``.
public enum AgentMessageTeamKind {
    public static let note = "note"
    public static let order = "order"
    public static let ask = "ask"
    public static let blocked = "blocked"
    public static let stop = "stop"
    /// Lines of a folder team's MAILBOX.md relayed by the app (`cmux team attach`): stored only
    /// by the app's own relay; a socket sender that gives it is stored as a note.
    public static let mailbox = "mailbox"
    /// The lead digest of the app's team notifier (team-tune, 7 Dec 2026): board lines to act
    /// on, from no seat, so it carries no reply line. Stored only by the app's notifier; a socket
    /// sender that gives it is stored as a note.
    public static let digest = "digest"
    /// Every kind the journal stores.
    public static let all: Set<String> = [note, order, ask, blocked, stop, mailbox, digest]
    /// The kinds only the app itself stores; the socket stores a sender's as a note.
    public static let appOnly: Set<String> = [mailbox, digest]
}

/// What a sender supplies; the store assigns ids and timestamps.
public struct AgentMessageDraft: Sendable, Equatable {
    public var senderName: String
    public var senderSurfaceId: String?
    public var senderWorkspaceId: String?
    public var recipientSurfaceId: String
    public var recipientWorkspaceId: String?
    public var body: String
    public var threadId: String?
    public var inReplyTo: String?
    /// See ``AgentMessage/kind``, ``AgentMessage/team`` and
    /// ``AgentMessage/coalesceKey``.
    public var kind: String?
    public var team: String?
    public var coalesceKey: String?

    public init(
        senderName: String,
        senderSurfaceId: String? = nil,
        senderWorkspaceId: String? = nil,
        recipientSurfaceId: String,
        recipientWorkspaceId: String? = nil,
        body: String,
        threadId: String? = nil,
        inReplyTo: String? = nil,
        kind: String? = nil,
        team: String? = nil,
        coalesceKey: String? = nil
    ) {
        self.senderName = senderName
        self.senderSurfaceId = senderSurfaceId
        self.senderWorkspaceId = senderWorkspaceId
        self.recipientSurfaceId = recipientSurfaceId
        self.recipientWorkspaceId = recipientWorkspaceId
        self.body = body
        self.threadId = threadId
        self.inReplyTo = inReplyTo
        self.kind = kind
        self.team = team
        self.coalesceKey = coalesceKey
    }
}

/// What a recipient opt-out applies to.
public enum AgentMessageRecipientScope: String, Codable, Sendable, CaseIterable {
    /// One surface (the agent running in it).
    case surface
    /// Every surface in a workspace.
    case workspace
}

/// Why messages to a recipient are turned off.
public enum AgentMessageBlock: Sendable, Equatable {
    /// Agent messages are off for the whole app (`agentMessages.enabled`).
    case messagesDisabled
    /// The recipient surface turned messages off.
    case recipientDisabled(surfaceId: String)
    /// The recipient's workspace turned messages off.
    case workspaceDisabled(workspaceId: String)

    /// Stable code stored as a failed message's ``AgentMessage/failureReason``.
    public var reason: String {
        switch self {
        case .messagesDisabled: return "messages_disabled"
        case .recipientDisabled: return "recipient_disabled"
        case .workspaceDisabled: return "workspace_disabled"
        }
    }
}

/// The store refused a message because messages are turned off for its
/// recipient. Nothing was stored.
public struct AgentMessageBlockedError: Error, Equatable, Sendable {
    public let block: AgentMessageBlock

    public init(block: AgentMessageBlock) {
        self.block = block
    }
}

/// Why a draft was not accepted into the store.
public enum AgentMessageValidationError: Error, Equatable, Sendable {
    case emptyBody
    case bodyTooLarge(limit: Int)
    /// The body holds a control character other than newline or tab. These
    /// are rejected at append so no delivery path can carry escape sequences.
    case controlCharacterInBody
    case invalidSenderName
    case missingRecipient
    /// A team field (kind, team, coalesce key) is not one line of at most
    /// ``AgentMessageDraft/maximumTeamFieldLength`` characters, or the kind
    /// is not one of ``AgentMessageTeamKind/all``.
    case invalidTeamField
}

extension AgentMessageDraft {
    /// Largest accepted body, in UTF-8 bytes.
    public static let maximumBodyBytes = 32 * 1024
    /// Longest accepted sender name, in characters.
    public static let maximumSenderNameLength = 64
    /// Sender name used when the caller gives none.
    public static let defaultSenderName = "agent"
    /// Longest team field (kind, team folder, coalesce key), in characters.
    public static let maximumTeamFieldLength = 1_024

    /// Returns the draft with its sender name trimmed and defaulted, or throws
    /// when it cannot be stored.
    public func validated() throws -> AgentMessageDraft {
        var draft = self
        guard !draft.recipientSurfaceId.isEmpty else {
            throw AgentMessageValidationError.missingRecipient
        }
        guard !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentMessageValidationError.emptyBody
        }
        guard draft.body.utf8.count <= Self.maximumBodyBytes else {
            throw AgentMessageValidationError.bodyTooLarge(limit: Self.maximumBodyBytes)
        }
        guard !Self.containsForbiddenControlCharacter(draft.body, allowLineBreaks: true) else {
            throw AgentMessageValidationError.controlCharacterInBody
        }
        for field in [draft.kind, draft.team, draft.coalesceKey].compactMap({ $0 }) {
            guard !field.isEmpty, field.count <= Self.maximumTeamFieldLength,
                  !Self.containsForbiddenControlCharacter(field, allowLineBreaks: false) else {
                throw AgentMessageValidationError.invalidTeamField
            }
        }
        if let kind = draft.kind, !AgentMessageTeamKind.all.contains(kind) {
            throw AgentMessageValidationError.invalidTeamField
        }
        let name = draft.senderName.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            draft.senderName = Self.defaultSenderName
        } else {
            guard name.count <= Self.maximumSenderNameLength,
                  !Self.containsForbiddenControlCharacter(name, allowLineBreaks: false) else {
                throw AgentMessageValidationError.invalidSenderName
            }
            draft.senderName = name
        }
        return draft
    }

    /// True when `text` holds a C0 control (other than newline and tab when
    /// `allowLineBreaks`), DEL, or a C1 control.
    static func containsForbiddenControlCharacter(_ text: String, allowLineBreaks: Bool) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0A, 0x09:
                return !allowLineBreaks
            case 0x00...0x1F, 0x7F, 0x80...0x9F:
                return true
            default:
                return false
            }
        }
    }
}
