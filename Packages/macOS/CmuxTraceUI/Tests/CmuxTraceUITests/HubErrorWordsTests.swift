import CmuxTrace
import Foundation
import Testing
@testable import CmuxTraceUI

/// What a team refuses, said to the person: one sentence of their own for every refusal, never
/// the words an agent reads in its terminal.
struct HubErrorWordsTests {
    /// Every refusal a team can give, each with what it carries.
    private static let all: [SessionLinkError] = [
        .notLinked, .ended, .unknownMember(name: "Docs", members: ["CEO", "Backend"]), .unknownMember(name: "", members: []), .toSelf, .emptyMessage, .tooLong,
        .invalidName("all"), .duplicateName("Tests"), .ownerThroughCEO(ceo: "CEO"),
        .refused("A seat is never let go."), .refused("Draft \"d1\" changed: approve version 2 with cmux draft."), .notSaved,
        .mayNotHire("Only the CEO and leads hire, when the workload needs it. Ask Backend."),
        .modelNotAllowed(rank: .technicalLead, allowed: ["claude-opus-5-5 at max", "gpt-6-astra at ultra"]), .modelNotAllowed(rank: .worker, allowed: []),
    ]

    @Test func noSentenceForThePersonIsTheOneAnAgentReads() {
        for error in Self.all {
            let sentence = HubErrorWords.sentence(for: error)
            #expect(!sentence.isEmpty)
            #expect(sentence != error.explanation, "\(error)")
            // Never a command, never "your user", never the plumbing.
            for word in ["your user", "cmux ", "--", "session is not linked", "This link"] {
                #expect(!sentence.contains(word), "\(error): \(sentence)")
            }
        }
    }

    @Test func aMessageRefusedForAReasonOfItsOwnSaysIt() {
        #expect(HubRefusal(error: .alreadyLeft("Tests")).sentence == "Not sent. Tests already left the team.")
        // The refusals a message always had keep their own words.
        #expect(HubRefusal(error: .notSaved).sentence == "Not sent: the app could not save it.")
        #expect(HubRefusal(error: .toSelf).sentence == "Not sent.")
    }
}
