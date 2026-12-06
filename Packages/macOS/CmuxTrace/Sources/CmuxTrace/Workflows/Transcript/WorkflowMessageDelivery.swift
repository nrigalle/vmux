/// Delivers a message to an idle agent the way a person does: pastes it into the agent's terminal,
/// presses Enter, and takes the transcript growing as the proof the agent received it.
///
/// Enter is a separate write, ``settleDelay`` after the paste, so the composer has taken the pasted
/// text first. When the transcript has not grown within ``confirmTimeout``, Enter is pressed once
/// more: a composer that took the first Enter as a new line submits on the second, and an empty
/// composer ignores it.
public struct WorkflowMessageDelivery: Sendable {
    /// Why a message was not delivered.
    public enum Failure: Error, Sendable, Hashable {
        /// The agent's terminal no longer takes input.
        case terminalClosed
        /// Enter was pressed twice and the agent recorded nothing.
        case notReceived
    }

    /// Wait between the paste and Enter.
    public static let settleDelay: Duration = .milliseconds(300)
    /// Longest wait for the transcript to grow after each Enter.
    public static let confirmTimeout: Duration = .seconds(4)
    /// How often the transcript is checked meanwhile.
    public static let pollInterval: Duration = .milliseconds(250)

    private let sleep: @Sendable (Duration) async throws -> Void

    /// Creates a delivery.
    /// - Parameter sleep: Waits; tests pass a virtual clock.
    public init(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// Pastes `text`, presses Enter and waits until the transcript records it.
    /// - Parameters:
    ///   - text: The message, sent as typed text: new lines stay inside the message.
    ///   - paste: Pastes text into the agent's terminal; false when the terminal is gone.
    ///   - pressEnter: Presses Enter in it; false when the terminal is gone.
    ///   - source: The agent's transcript.
    /// - Throws: ``Failure``, or `CancellationError` when the task is cancelled.
    public func deliver(
        _ text: String,
        paste: @MainActor @Sendable (String) -> Bool,
        pressEnter: @MainActor @Sendable () -> Bool,
        source: any WorkflowTurnSource
    ) async throws {
        let before = await source.transcriptSize() ?? 0
        guard await paste(text) else { throw Failure.terminalClosed }
        try await sleep(Self.settleDelay)
        for _ in 0..<2 {
            guard await pressEnter() else { throw Failure.terminalClosed }
            var waited = Duration.zero
            while waited < Self.confirmTimeout {
                try await sleep(Self.pollInterval)
                waited += Self.pollInterval
                if let size = await source.transcriptSize(), size > before { return }
            }
        }
        throw Failure.notReceived
    }
}
