import Foundation
import Testing
@testable import CmuxTrace

/// Launch arguments preserve explicit choices and omit absent reasoning settings.
@Suite("Team launch integration")
struct TeamLaunchIntegrationTests {
    /// An empty persisted effort must not become a provider option with an empty value.
    @Test(arguments: [SessionProvider.claude, .codex])
    func emptyEffortDoesNotReachProvider(provider: SessionProvider) throws {
        let hire = SessionLinkHire(name: "W", rank: .worker, provider: provider, model: "no-effort", effort: "", role: "Check output")
        let saved = try JSONDecoder().decode(SessionLinkHire.self, from: JSONEncoder().encode(hire))
        #expect(saved.launchEffort == nil)
        let arguments = NewSessionRequest(provider: provider, folder: "/work", model: saved.model, effort: saved.effort).launches()[0].arguments
        #expect(!arguments.contains("--effort"))
        #expect(!arguments.contains { $0.hasPrefix("model_reasoning_effort=") })
        #expect(arguments.contains("no-effort"))
    }

    /// Every delivered envelope keeps the proof rule and the no-forecast reminder.
    @Test func deliveredMessageCarriesNoTimeEstimates() {
        let message = SessionLinkMessage(id: "abc", kind: .message, from: UUID(), to: UUID(), text: "Check output", createdAt: Date())
        let delivered = SessionLinkPrompt(workspaceName: "Work").delivery(of: message, from: "Lead", alsoTo: [])
        #expect(delivered.contains("No time estimates."))
        #expect(delivered.contains("Prove every fact you share."))
    }
}
