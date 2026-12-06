public import CmuxTrace
public import Foundation

/// Plain hook activity supplied by the app.
public enum HubMemberActivity: Sendable, Equatable {
    case working
    case stopped(since: Date)
    case atQuestion
    case exited(lastSeen: Date?)
    case unknown(evidence: String)

    /// Carries the host's verified observation into the UI without inventing activity.
    public init(_ activity: SessionLinkMemberActivity) {
        switch activity {
        case .working: self = .working
        case let .stopped(since): self = .stopped(since: since)
        case .atQuestion: self = .atQuestion
        case let .exited(lastSeen): self = .exited(lastSeen: lastSeen)
        case let .unknown(evidence): self = .unknown(evidence: evidence)
        case .parked, .lettingGo, .parkingFailed, .retired:
            // The roster renderer supplies these labels and recovery actions before activity.
            self = .unknown(evidence: "")
        }
    }
}

/// The two explicit member operations handled by the host.
public enum HubRecoveryAction: Sendable, Equatable { case letGo, bringBack }

/// How a VAS start ended, as the app answers the start window.
public enum HubStartResult: Sendable, Equatable {
    /// The CEO and the CTO run, and the team that holds them is this one.
    case started(linkID: UUID)
    /// Nothing usable was started; why, one sentence for the person.
    case failed(String)
}

/// A seat a VAS starts with, as the start window shows it: the app creates both seats, each a new
/// session in its own pane started without asking, and the window only says what they will be
/// (6 Oct 12:07). The host passes the ones it creates; ``standard`` are his.
public struct HubVASSeat: Sendable, Equatable, Identifiable {
    /// "CEO" or "CTO".
    public let title: String
    /// The agent the seat runs.
    public let provider: SessionProvider
    /// The model as a person says it: "Opus 5.5", "GPT-6 Astra".
    public let modelName: String
    /// The effort it starts with: "max", "ultra".
    public let effort: String
    /// What the seat does, one line.
    public let role: String

    public var id: String { title }

    /// A seat as the app creates it.
    public init(title: String, provider: SessionProvider, modelName: String, effort: String, role: String) {
        self.title = title
        self.provider = provider
        self.modelName = modelName
        self.effort = effort
        self.role = role
    }

    /// Provider, model, effort and rights on one line: "Claude Opus 5.5 · max · without asking".
    public var line: String {
        [
            provider.displayName + " " + modelName, effort,
            String(localized: "trace.hub.vas.withoutAsking", defaultValue: "without asking", bundle: .module),
        ].joined(separator: " · ")
    }

    /// The seats as the team defines them (``SessionLinkSeat/choice``, the owner's choice of 6 Oct
    /// 12:40): the CEO on Codex GPT-6 Astra at ultra, the CTO on Claude Opus 5.5 at max, both
    /// started without asking. What each seat does stays with the seat: the CEO agrees plans with
    /// the CTO and brings them to the person, the CTO runs the technical leads.
    public static var standard: [HubVASSeat] {
        SessionLinkSeat.allCases.map { seat in
            let choice = seat.choice
            let role = switch seat {
            case .ceo: String(localized: "trace.hub.vas.ceoRole", defaultValue: "Agrees plans with the CTO and brings them to you", bundle: .module)
            case .cto: String(localized: "trace.hub.details.ctoRole", defaultValue: "Runs the technical leads", bundle: .module)
            }
            return HubVASSeat(
                title: seat.title, provider: choice.provider,
                modelName: HubDetailsModelName.modelName(provider: choice.provider, modelID: choice.model) ?? choice.model,
                effort: choice.efforts.first ?? "", role: role
            )
        }
    }
}
