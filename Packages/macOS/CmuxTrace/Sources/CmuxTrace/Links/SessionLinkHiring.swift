public import Foundation

/// Fixed hiring rights: the CEO hires technical leads, and a technical lead hires its own workers.
public enum SessionLinkHiringRights {
    /// The only role the CEO hires.
    public static let ofSeats: Set<SessionLinkRole> = [.technicalLead]
    /// The levels a member that holds no seat hires, by its own level: a technical lead hires
    /// its workers. A level that is not here hires nobody, nor does a member without a level.
    public static let byLevel: [SessionLinkRole: Set<SessionLinkRole>] = [.technicalLead: [.worker]]

    /// Who hires, in words.
    public static let whoHires = "the CEO and the technical leads"

    /// Some levels in words, in the order of the levels: "a technical lead or a worker".
    public static func words(for levels: Set<SessionLinkRole>) -> String {
        list(SessionLinkRole.allCases.filter(levels.contains).map { "a \($0.title)" }, last: "or")
    }

    /// Why a member may not hire at a level, in a sentence for it.
    /// - Parameters:
    ///   - levels: The levels it may hire, empty when it hires nobody.
    ///   - whoCan: The names of the members that may hire at that level, to send it to them.
    static func refusal(of level: SessionLinkRole, levels: Set<SessionLinkRole>, whoCan: [String]) -> String {
        guard levels.isEmpty else { return "You may hire \(words(for: levels)), not a \(level.title)." }
        let ask = whoCan.isEmpty ? "" : " Ask \(list(whoCan, last: "or"))."
        switch level {
        case .ceo, .cto: return "Nobody hires a lead: your user chooses the CEO and the CTO."
        case .technicalLead: return "Only the CEO hires technical leads." + (whoCan.isEmpty ? " This team has neither yet: your user chooses them." : ask)
        case .worker: return "Only a technical lead hires its workers." + (whoCan.isEmpty ? " This team has none." : ask)
        }
    }

    /// Words in a row: "A", "A or B", "A, B or C".
    static func list(_ words: [String], last: String) -> String {
        guard words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " \(last) " + words[words.count - 1]
    }
}

/// The numbers of hiring, with the rights and the table above.
extension SessionLink {
    /// How many identity colors the hub draws members in. A member's ``SessionLinkMember/colorIndex``
    /// is one of them from the day it joins.
    public static let memberColorCount = 10
    /// Most hires that failed kept in a team for the person to read; older ones are put away.
    public static let failedHiresKept = 5
    /// Most failed hires kept once they are put away, for their requests to stay used: the
    /// newest. A request is sent again within moments, never after that many other failures.
    public static let putAwayHiresKept = 200
}

/// Fixed seat choices. Staff may choose any installed model; the launch catalog checks availability and effort.
public struct SessionLinkHiringRule: Sendable, Hashable {
    /// One thing a level may run: a model of one agent, at one of some efforts.
    public struct Choice: Sendable, Hashable {
        /// The agent that runs the model.
        public let provider: SessionProvider
        /// The model's id, as the agent's command takes it.
        public let model: String
        /// The reasoning efforts it may be started at, as the command takes them.
        public let efforts: [String]

        /// Creates a choice.
        public init(provider: SessionProvider, model: String, efforts: [String]) {
            self.provider = provider
            self.model = model
            self.efforts = efforts
        }

        /// The choice in words an agent can type from: "claude-opus-5-5 at medium or high".
        public var description: String {
            "\(model) at \(efforts.joined(separator: " or "))"
        }
    }

    /// Fixed seat choices. Entries for staff do not restrict their model or effort.
    public let choices: [SessionLinkRole: [Choice]]

    /// Creates a table. The app's lab build gives one of small models, so that its tests do
    /// not run the large ones.
    public init(choices: [SessionLinkRole: [Choice]]) {
        self.choices = choices
    }

    /// The fixed seats; staff choices are checked against the provider's available models.
    public static let standard = SessionLinkHiringRule(choices: [
        .ceo: [Choice(provider: .claude, model: "claude-opus-5-5", efforts: ["max"]), Choice(provider: .codex, model: "gpt-6-astra", efforts: ["ultra"])],
        .cto: [Choice(provider: .claude, model: "claude-opus-5-5", efforts: ["max"]), Choice(provider: .codex, model: "gpt-6-astra", efforts: ["ultra"])],
    ])

    /// What a level may run, each choice in words: what a refusal lists.
    public func allowed(for rank: SessionLinkRole) -> [String] {
        (choices[rank] ?? []).map(\.description)
    }

    /// The agent that runs a model, by the table; nil for a model no level may run. For a
    /// command that names a model and no agent.
    public func provider(ofModel model: String) -> SessionProvider? {
        SessionLinkRole.allCases.lazy.compactMap { choices[$0]?.first { $0.model == model }?.provider }.first
    }

    /// Checks fixed seats and installation. The provider catalog must also validate staff availability and effort.
    /// - Parameter installedModels: The ids of the models this Mac can start.
    public func problem(in hire: SessionLinkHire, installedModels: Set<String>) -> SessionLinkError? {
        let fits = (choices[hire.rank] ?? []).contains {
            $0.provider == hire.provider && $0.model == hire.model && $0.efforts.contains(hire.effort)
        }
        guard hire.rank == .technicalLead || hire.rank == .worker || fits else {
            return .modelNotAllowed(rank: hire.rank, allowed: allowed(for: hire.rank))
        }
        guard installedModels.contains(hire.model) else { return .modelNotInstalled(hire.model) }
        return nil
    }
}

/// What a member asks for when it hires: who, at what level, on what, to do what, and why.
public struct SessionLinkHire: Sendable, Hashable, Codable {
    /// The name the others will call it by.
    public var name: String
    /// The level it is hired at, which it keeps.
    public var rank: SessionLinkRole
    /// The agent to start.
    public var provider: SessionProvider
    /// The model and the effort to start it with, as the agent's command takes them.
    public var model: String
    public var effort: String
    /// What it does in the team.
    public var role: String
    /// Its first assignment, empty for none.
    public var task: String

    /// The launch option, absent for a model with no effort setting.
    public var launchEffort: String? { effort.isEmpty ? nil : effort }

    /// Creates a hire. Outer spaces are dropped from every text; empty effort means no setting.
    public init(name: String, rank: SessionLinkRole, provider: SessionProvider, model: String, effort: String, role: String, task: String = "") {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.name = trimmed(name)
        self.rank = rank
        self.provider = provider
        self.model = trimmed(model)
        self.effort = trimmed(effort)
        self.role = trimmed(role)
        self.task = trimmed(task)
    }

    private enum CodingKeys: String, CodingKey {
        case name, rank, provider, model, effort, role, task
    }

    /// Reads a hire, also one an earlier build wrote down without its reason.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        rank = try container.decode(SessionLinkRole.self, forKey: .rank)
        provider = try container.decode(SessionProvider.self, forKey: .provider)
        model = try container.decode(String.self, forKey: .model)
        effort = try container.decode(String.self, forKey: .effort)
        role = try container.decode(String.self, forKey: .role)
        task = try container.decodeIfPresent(String.self, forKey: .task) ?? ""
    }
}

/// A hire that was accepted and is not a member yet. It is written down, and saved, before
/// anything is opened for it: asked again under the same request id it is the same hire, it
/// holds its place in the team from that moment, and after a crash the app finds what it had
/// begun. Nothing is deliverable to it: it becomes a member only once its agent runs.
public struct SessionLinkPendingHire: Sendable, Hashable, Identifiable, Codable {
    /// How far the hire went.
    public enum State: Sendable, Hashable, Codable {
        /// Accepted; nothing is opened yet.
        case scheduled
        /// The app is opening its terminal and starting its agent.
        case starting
        /// It could not be started; why. It holds no place in the team any more.
        case failed(reason: String)
    }

    /// Why a hire an earlier build left waiting for an agreement is not started (wave M).
    public static let agreementRetiredReason = "It waited for an agreement that no longer exists: hire it again after your user says yes."

    /// The id of the request that asked for it: a request repeated under the same id is this hire.
    public let requestID: String
    /// What was asked: who, at what level, on what, to do what.
    public let hire: SessionLinkHire
    /// The member that hired it, which it will report to.
    public internal(set) var hirer: UUID
    /// When it was accepted and written down.
    public let scheduledAt: Date
    /// How far it went.
    public var state: State
    /// The identity color kept for it, which it has from the moment it shows as starting.
    public let colorIndex: Int

    public var id: String { requestID }

    /// Creates a pending hire.
    public init(
        requestID: String, hire: SessionLinkHire, hirer: UUID, scheduledAt: Date, state: State = .scheduled, colorIndex: Int = 0
    ) {
        self.requestID = requestID
        self.hire = hire
        self.hirer = hirer
        self.scheduledAt = scheduledAt
        self.state = state
        self.colorIndex = colorIndex
    }

    private enum CodingKeys: String, CodingKey {
        case requestID, hire, hirer, scheduledAt, state, colorIndex
    }

    /// Reads a pending hire, also one an earlier build wrote down: one that waited for an
    /// agreement reads as failed, since agreements per hire are gone.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try container.decode(String.self, forKey: .requestID)
        hire = try container.decode(SessionLinkHire.self, forKey: .hire)
        hirer = try container.decode(UUID.self, forKey: .hirer)
        scheduledAt = try container.decode(Date.self, forKey: .scheduledAt)
        state = (try? container.decode(State.self, forKey: .state)) ?? .failed(reason: Self.agreementRetiredReason)
        colorIndex = try container.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
    }

    /// Whether it failed: it then counts for nothing, neither a place in the team nor its name.
    public var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }
}

/// The introduction a hire's agent is given on its command line, as its first prompt: the app
/// writes it down before the agent starts, so the text it got and the reference that proves
/// its receipt are known whatever happens next. It is never typed as well. It is not kept in
/// the teams' file, whose layout stays as it is: the app keeps it until the hire joins.
public struct SessionLinkLaunchIntroduction: Sendable, Hashable, Codable {
    /// The reference its introduction message carries.
    public let reference: String
    /// Its text, exactly as the agent is given it.
    public let text: String
    public var linkID: UUID?

    /// Creates the introduction given at a launch.
    public init(reference: String, text: String, linkID: UUID? = nil) {
        self.reference = reference
        self.text = text
        self.linkID = linkID
    }
}

/// What the hires of a team may start with, at most: the person's choice when they start the
/// team, which they can change later. It is a ceiling: the app, which knows what a hirer was
/// started with, gives a hire the lesser of that and this, and this when it does not know.
public enum SessionLinkHirePermissions: String, Sendable, Hashable, Codable, CaseIterable {
    case askFirst = "asksFirst"
    case withoutAsking

    /// The launch mode shown in the existing team picker.
    public var words: String { self == .withoutAsking ? "without asking" : "asks first" }

    /// The provider mode recorded on each launched member.
    public var rights: SessionLinkRights { self == .withoutAsking ? .withoutAsking : .asksFirst }
}
