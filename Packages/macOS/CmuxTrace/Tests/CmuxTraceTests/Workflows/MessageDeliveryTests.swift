import Foundation
import os
import Testing
@testable import CmuxTrace

@Suite("Message delivery")
struct MessageDeliveryTests {
    /// A terminal and its transcript: the transcript grows when Enter is pressed the `receivingEnter`th time.
    private final class Agent: Sendable {
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let receivingEnter: Int?
        let isOpen: Bool

        init(receivingEnter: Int?, isOpen: Bool = true) {
            self.receivingEnter = receivingEnter
            self.isOpen = isOpen
        }

        var enters: Int { events.withLock { $0.filter { $0 == "enter" }.count } }

        func record(_ event: String) {
            events.withLock { $0.append(event) }
        }
    }

    private actor Transcript: WorkflowTurnSource {
        let agent: Agent

        init(agent: Agent) {
            self.agent = agent
        }

        func turnEnded(since sinceMs: Double) -> Bool { false }
        var lastAssistantText: String { "" }

        func transcriptSize() -> UInt64? {
            guard let receiving = agent.receivingEnter, agent.enters >= receiving else { return 100 }
            return 180
        }
    }

    private func deliver(to agent: Agent) async throws {
        let delivery = WorkflowMessageDelivery { duration in
            agent.record(duration == WorkflowMessageDelivery.settleDelay ? "settle" : "poll")
            await Task.yield()
        }
        try await delivery.deliver(
            "line one\nline two",
            paste: { text in
                agent.record("paste \(text)")
                return agent.isOpen
            },
            pressEnter: {
                agent.record("enter")
                return agent.isOpen
            },
            source: Transcript(agent: agent)
        )
    }

    @Test func theMessageIsPastedThenSubmittedOnceTheComposerSettled() async throws {
        let agent = Agent(receivingEnter: 1)
        try await deliver(to: agent)
        #expect(agent.events.withLock { $0 } == ["paste line one\nline two", "settle", "enter", "poll"])
    }

    @Test func enterIsPressedAgainWhenTheFirstOneWasNotReceived() async throws {
        let agent = Agent(receivingEnter: 2)
        try await deliver(to: agent)
        let events = agent.events.withLock { $0 }
        let pollsPerEnter = Int(WorkflowMessageDelivery.confirmTimeout / WorkflowMessageDelivery.pollInterval)
        #expect(agent.enters == 2)
        #expect(events.prefix(3) == ["paste line one\nline two", "settle", "enter"])
        #expect(events.dropFirst(3).prefix(pollsPerEnter).allSatisfy { $0 == "poll" })
        #expect(events.dropFirst(3 + pollsPerEnter) == ["enter", "poll"])
    }

    @Test func aMessageTheAgentNeverRecordsFailsAfterTwoEnters() async throws {
        let agent = Agent(receivingEnter: nil)
        await #expect(throws: WorkflowMessageDelivery.Failure.notReceived) {
            try await deliver(to: agent)
        }
        #expect(agent.enters == 2)
    }

    @Test func aClosedTerminalFailsWithoutPressingEnter() async throws {
        let agent = Agent(receivingEnter: 1, isOpen: false)
        await #expect(throws: WorkflowMessageDelivery.Failure.terminalClosed) {
            try await deliver(to: agent)
        }
        #expect(agent.enters == 0)
    }
}
