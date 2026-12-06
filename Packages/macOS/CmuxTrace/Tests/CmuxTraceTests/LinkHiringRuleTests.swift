import Foundation
import Testing
@testable import CmuxTrace

/// The rules of hiring kept as data: who may hire whom, what a hire may run, how large a team
/// may get, and what a hire starts with.
@Suite("Hiring rules")
struct LinkHiringRuleTests {
    private func hire(_ rank: SessionLinkRole, _ provider: SessionProvider, _ model: String, _ effort: String) -> SessionLinkHire {
        SessionLinkHire(name: "Tests", rank: rank, provider: provider, model: model, effort: effort, role: "Covers the export.")
    }

    private let installed: Set<String> = ["claude-opus-5-5", "gpt-6-astra", "gpt-6.1-sol"]

    @Test func aLeadRunsOpusAtMaxOrAstraAtUltraAndNothingElse() {
        let rule = SessionLinkHiringRule.standard
        #expect(rule.problem(in: hire(.ceo, .claude, "claude-opus-5-5", "max"), installedModels: installed) == nil)
        #expect(rule.problem(in: hire(.ceo, .codex, "gpt-6-astra", "ultra"), installedModels: installed) == nil)
        let allowed = ["claude-opus-5-5 at max", "gpt-6-astra at ultra"]
        #expect(rule.allowed(for: .ceo) == allowed)
        // Another effort, another model, the model of another level, or a provider that does
        // not run that model: each is refused with what a lead may run.
        for wrong in [
            hire(.ceo, .claude, "claude-opus-5-5", "high"),
            hire(.ceo, .claude, "claude-sonnet-5", "max"),
            hire(.ceo, .codex, "gpt-6.1-sol", "high"),
            hire(.ceo, .codex, "claude-opus-5-5", "max"),
            hire(.ceo, .claude, "", ""),
        ] {
            #expect(rule.problem(in: wrong, installedModels: installed) == .modelNotAllowed(rank: .ceo, allowed: allowed))
        }
    }

    /// Staff choices are restricted only by the live provider catalog, outside this seat rule.
    @Test func staffMayUseAnyInstalledModelAndEffort() {
        let rule = SessionLinkHiringRule.standard
        for rank in [SessionLinkRole.technicalLead, .worker] {
            for effort in ["low", "max", "ultra", ""] {
                #expect(rule.problem(in: hire(rank, .codex, "gpt-6-astra", effort), installedModels: installed) == nil)
            }
        }
    }

    @Test func aModelThatIsNotInstalledIsRefusedNeverReplaced() {
        let rule = SessionLinkHiringRule.standard
        // Allowed for its level, but Codex does not list it on this Mac.
        #expect(rule.problem(in: hire(.ceo, .codex, "gpt-6-astra", "ultra"), installedModels: ["claude-opus-5-5"]) == .modelNotInstalled("gpt-6-astra"))
        #expect(rule.problem(in: hire(.worker, .claude, "claude-opus-5-5", "high"), installedModels: []) == .modelNotInstalled("claude-opus-5-5"))
        // What its level may not run is said first: installing it would not help.
        #expect(rule.problem(in: hire(.worker, .codex, "gpt-6-astra", "ultra"), installedModels: []) == .modelNotInstalled("gpt-6-astra"))
    }

    @Test func theTableSaysWhichAgentRunsAModel() {
        let rule = SessionLinkHiringRule.standard
        #expect(rule.provider(ofModel: "claude-opus-5-5") == .claude)
        #expect(rule.provider(ofModel: "gpt-6-astra") == .codex)
        #expect(rule.provider(ofModel: "gpt-6.1-sol") == nil)
        #expect(rule.provider(ofModel: "claude-haiku-4-5") == nil)
    }

    @Test func anotherTableCanStandIn() {
        // What a lab build gives so that its tests do not run the large models.
        let small = SessionLinkHiringRule.Choice(provider: .claude, model: "claude-haiku-4-5", efforts: ["low"])
        let rule = SessionLinkHiringRule(choices: [.ceo: [small], .worker: [small]])
        #expect(rule.problem(in: hire(.ceo, .claude, "claude-haiku-4-5", "low"), installedModels: ["claude-haiku-4-5"]) == nil)
        #expect(rule.problem(in: hire(.ceo, .claude, "claude-opus-5-5", "max"), installedModels: installed) == .modelNotAllowed(rank: .ceo, allowed: ["claude-haiku-4-5 at low"]))
        // Staff choices do not depend on a seat table.
        #expect(rule.problem(in: hire(.technicalLead, .claude, "claude-haiku-4-5", "low"), installedModels: ["claude-haiku-4-5"]) == nil)
    }

    @Test func aHireKeepsWhatItWasAskedWithoutOuterSpaces() {
        let hire = SessionLinkHire(name: "  Tests ", rank: .worker, provider: .codex, model: " gpt-6.1-sol ", effort: " high ", role: "  Covers the export.\n", task: " Cover the empty file case. ")
        #expect(hire.name == "Tests")
        #expect(hire.model == "gpt-6.1-sol")
        #expect(hire.effort == "high")
        #expect(hire.role == "Covers the export.")
        #expect(hire.task == "Cover the empty file case.")
        #expect(SessionLinkHire(name: "T", rank: .cto, provider: .claude, model: "m", effort: "e", role: "r").task.isEmpty)
    }

}
