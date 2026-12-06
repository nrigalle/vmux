public import Foundation

/// The four fixed roles of a team; legacy lead and manager values read as technical leads.
public enum SessionLinkRole: String, Sendable, Hashable, Codable, CaseIterable {
    case ceo, cto, technicalLead, worker

    /// The role's readable name.
    public var title: String {
        switch self {
        case .ceo: "CEO"
        case .cto: "CTO"
        case .technicalLead: "technical lead"
        case .worker: "worker"
        }
    }

    /// The role's CLI spelling.
    public var commandWord: String { self == .technicalLead ? "technical-lead" : rawValue }

    /// Accepts only the fixed roles from commands.
    public init?(word: String) {
        guard let role = Self.allCases.first(where: { $0.commandWord == word.lowercased() }) else { return nil }
        self = role
    }

    /// Maps retired ranks without retaining arbitrary organisation behavior.
    public init(from decoder: any Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        if word == "lead" || word == "manager" { self = .technicalLead }
        else if let role = Self(rawValue: word) { self = role }
        else { self = .worker }
    }

    /// The namespaced skill for this role.
    public var skillName: String {
        switch self {
        case .ceo: "vmux-ceo"
        case .cto: "vmux-cto"
        case .technicalLead: "vmux-lead"
        case .worker: "vmux-worker"
        }
    }
}

/// The two roles chosen at team creation, CEO and CTO.
public enum SessionLinkSeat: String, Sendable, Hashable, Codable, CaseIterable {
    case ceo
    case cto

    /// The seat's name as everyone reads it.
    public var title: String {
        rawValue.uppercased()
    }

    /// What the app starts in the seat when a VAS starts, both without asking (6 Oct
    /// 12:40: "I want claude to be the CTO and codex to be the CEO"): Codex GPT-6 Astra at
    /// ultra for the CEO, Claude Opus 5.5 at max for the CTO. What a seat does stays with the
    /// seat, whichever agent holds it.
    public var choice: SessionLinkHiringRule.Choice {
        switch self {
        case .ceo: SessionLinkHiringRule.Choice(provider: .codex, model: "gpt-6-astra", efforts: ["ultra"])
        case .cto: SessionLinkHiringRule.Choice(provider: .claude, model: "claude-opus-5-5", efforts: ["max"])
        }
    }
}

/// One agent session of a link: the terminal it runs in, the name the others call it by, and its role.
public struct SessionLinkMember: Sendable, Hashable, Identifiable, Codable {
    /// The terminal the session runs in.
    public internal(set) var panelID: UUID
    /// The session, when the app knows it; it finds the transcript that confirms a message arrived.
    public var sessionID: SessionID?
    /// Claude Code or Codex.
    public var provider: SessionProvider
    /// The name the other members address it by, unique in the link.
    public var name: String
    /// What it does in the link; empty when only the shared brief applies.
    public var role: String
    /// The hiring lead of a worker; board and technical-lead parents come from fixed roles.
    public var supervisor: UUID?
    /// Its parking when it is let go or on its way back (wave L, L15), nil while on the team.
    public var parking: SessionLinkParking?
    /// What its agent may do without asking, as the app gave it at its hire or saw it at a stop
    /// (turn 74); nil when not known. A return rebuilds its rights from this alone.
    public var rights: SessionLinkRights?
    /// Its level in the team: the one it was hired at, or, for a session the person linked,
    /// the one they gave it themselves; nil for none. A level is never given by an agent.
    public var rank: SessionLinkRole?
    /// Its identity color in the hub, one of ``SessionLink/memberColorCount``: given when it
    /// joins and never changed, so what it wrote keeps its color while others come and go.
    public var colorIndex: Int
    /// When the app hired it; nil for a session the person linked themselves.
    public var hiredAt: Date?
    /// When it left the team; nil while it is in it. A member that left stays in the team's
    /// list, so what it wrote keeps its name and its color.
    public var leftAt: Date?
    /// The model and the effort the app started a hire with; nil for a session the person
    /// linked, which runs what they chose.
    public var model: String?
    public var effort: String?
    /// The id of the request it was hired by: asked again under that id, the hire is not done
    /// twice. Nil for a session the person linked.
    public var hireRequestID: String?

    public var id: UUID { panelID }

    /// Whether it is in the team now.
    public var isCurrent: Bool {
        leftAt == nil
    }

    /// Whether the app hired it, and so started its session itself.
    public var isHire: Bool {
        hiredAt != nil
    }

    /// Creates a member.
    public init(
        panelID: UUID, sessionID: SessionID?, provider: SessionProvider, name: String, role: String,
        supervisor: UUID? = nil, rank: SessionLinkRole? = nil,
        colorIndex: Int = 0, hiredAt: Date? = nil, leftAt: Date? = nil, model: String? = nil, effort: String? = nil, hireRequestID: String? = nil
    ) {
        self.panelID = panelID
        self.sessionID = sessionID
        self.provider = provider
        self.name = name
        self.role = role
        self.supervisor = supervisor
        self.rank = rank
        self.colorIndex = colorIndex
        self.hiredAt = hiredAt
        self.leftAt = leftAt
        self.model = model
        self.effort = effort
        self.hireRequestID = hireRequestID
    }

    private enum CodingKeys: String, CodingKey {
        case panelID, sessionID, provider, name, role, supervisor, rank
        case colorIndex, hiredAt, leftAt, model, effort, hireRequestID, parking, rights
    }

    /// Reads a member, also one saved before a field existed: such a member was never told the
    /// team's rules, nor the working rules. What a file of an earlier layout shows it was told
    /// of them is read from its texts, see ``SessionLinkDocument``.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        panelID = try container.decode(UUID.self, forKey: .panelID)
        sessionID = try container.decodeIfPresent(SessionID.self, forKey: .sessionID)
        provider = try container.decode(SessionProvider.self, forKey: .provider)
        name = try container.decode(String.self, forKey: .name)
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? ""
        supervisor = try container.decodeIfPresent(UUID.self, forKey: .supervisor)
        rank = try container.decodeIfPresent(SessionLinkRole.self, forKey: .rank)
        // Without a saved color the team gives it its place in the list, see ``SessionLink``.
        colorIndex = try container.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        hiredAt = try container.decodeIfPresent(Date.self, forKey: .hiredAt)
        leftAt = try container.decodeIfPresent(Date.self, forKey: .leftAt)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        effort = try container.decodeIfPresent(String.self, forKey: .effort)
        hireRequestID = try container.decodeIfPresent(String.self, forKey: .hireRequestID)
        // Every earlier parking phase is mapped (``SessionLinkParking/init(from:)``): a member
        // parked by an earlier build never reads as active.
        parking = try container.decodeIfPresent(SessionLinkParking.self, forKey: .parking)
        rights = try container.decodeIfPresent(SessionLinkRights.self, forKey: .rights)
    }
}
