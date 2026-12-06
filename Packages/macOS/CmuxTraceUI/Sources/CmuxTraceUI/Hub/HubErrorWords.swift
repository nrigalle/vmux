public import CmuxTrace
import Foundation

/// What a team refuses, in one sentence written for the person. Agents read
/// ``SessionLinkError/explanation`` for the same refusals in their terminals: those words name
/// commands and "your user", and are never shown in the hub or on the Details page.
///
/// The hub words its own refusals with it (a message, a removal, a report). The app can use it
/// too wherever it writes a reason the person will read, such as why a hire did not start.
public enum HubErrorWords {
    /// The refusal as the person reads it.
    public static func sentence(for error: SessionLinkError) -> String {
        switch error {
        case .notLinked:
            return String(localized: "trace.hub.error.notLinked", defaultValue: "This session is in no team.", bundle: .module)
        case .ended:
            return String(localized: "trace.hub.error.ended", defaultValue: "This team has ended.", bundle: .module)
        case let .unknownMember(name, _):
            guard !name.isEmpty else {
                return String(localized: "trace.hub.error.nobodyLeft", defaultValue: "Nobody of this conversation is in the team any more.", bundle: .module)
            }
            return String.localizedStringWithFormat(String(localized: "trace.hub.error.unknownMember", defaultValue: "No member is called “%@”.", bundle: .module), name)
        case .toSelf:
            return String(localized: "trace.hub.error.toSelf", defaultValue: "A member cannot write to itself.", bundle: .module)
        case .emptyMessage:
            return String(localized: "trace.hub.refused.empty", defaultValue: "There is nothing to send yet.", bundle: .module)
        case .tooLong:
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.refused.tooLong", defaultValue: "Too long to send: keep it under %lld characters, or put it in a file and send its path.", bundle: .module),
                Int64(SessionLink.maxMessageLength)
            )
        case let .invalidName(name):
            return String.localizedStringWithFormat(String(localized: "trace.hub.startRefused.invalidName", defaultValue: "“%@” cannot be a member’s name.", bundle: .module), name)
        case let .duplicateName(name):
            return String.localizedStringWithFormat(String(localized: "trace.hub.startRefused.duplicateName", defaultValue: "Two members cannot both be called “%@”.", bundle: .module), name)
        case let .ownerThroughCEO(ceo):
            return String.localizedStringWithFormat(String(localized: "trace.hub.error.ownerThroughCEO", defaultValue: "Only the CEO writes to you unprompted. The CEO is %@.", bundle: .module), ceo)
        case let .refused(problem):
            // A rule the team holds (a seat is never let go, a draft version that changed): its
            // sentence when it is written for anyone, never one that names commands for agents.
            let forAgents = ["cmux ", "your user", "--"].contains { problem.contains($0) }
            return forAgents || problem.isEmpty
                ? String(localized: "trace.hub.error.refused", defaultValue: "Not done: the team’s rules do not allow it.", bundle: .module)
                : String.localizedStringWithFormat(String(localized: "trace.hub.error.refusedBecause", defaultValue: "Not done. %@", bundle: .module), problem)
        case .notSaved:
            return String(localized: "trace.hub.error.notSaved", defaultValue: "The app could not save it, so nothing changed.", bundle: .module)
        case .mayNotHire:
            return String(localized: "trace.hub.error.mayNotHire", defaultValue: "Not hired: the CEO hires technical leads, and a technical lead hires its own workers.", bundle: .module)
        case let .modelNotAllowed(rank, allowed):
            guard !allowed.isEmpty else {
                return String.localizedStringWithFormat(String(localized: "trace.hub.error.noModelForLevel", defaultValue: "Not hired: no model is set for %@ on this Mac.", bundle: .module), level(rank))
            }
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.error.modelNotAllowed", defaultValue: "Not hired: %1$@ runs one of %2$@.", bundle: .module),
                level(rank), allowed.joined(separator: "; ")
            )
        case let .modelNotInstalled(model):
            return String.localizedStringWithFormat(String(localized: "trace.hub.error.modelNotInstalled", defaultValue: "Not hired: the model %@ is not installed on this Mac.", bundle: .module), model)
        case let .alreadyLeft(name):
            return String.localizedStringWithFormat(String(localized: "trace.hub.error.alreadyLeft", defaultValue: "%@ already left the team.", bundle: .module), name)
        case let .alreadyHired(name):
            return String.localizedStringWithFormat(String(localized: "trace.hub.error.alreadyHired", defaultValue: "%@ is already in the team.", bundle: .module), name)
        case let .outOfLine(recipient, writeTo):
            // A member wrote outside its line (6 Oct 12:11); whom it may write to.
            guard !writeTo.isEmpty else {
                return String.localizedStringWithFormat(String(localized: "trace.hub.error.outOfLine", defaultValue: "%@ is outside this member’s line.", bundle: .module), recipient)
            }
            return String.localizedStringWithFormat(
                String(localized: "trace.hub.error.outOfLineWriteTo", defaultValue: "%1$@ is outside this member’s line: it writes to %2$@ instead.", bundle: .module),
                recipient, writeTo.formatted(.list(type: .or))
            )
        }
    }

    /// A level as it reads in a sentence: "a lead".
    private static func level(_ rank: SessionLinkRole) -> String {
        switch rank {
        case .ceo: SessionLinkSeat.ceo.title
        case .cto: SessionLinkSeat.cto.title
        case .technicalLead: String(localized: "trace.hub.error.aTechnicalLead", defaultValue: "a technical lead", bundle: .module)
        case .worker: String(localized: "trace.hub.error.aWorker", defaultValue: "a worker", bundle: .module)
        }
    }
}
