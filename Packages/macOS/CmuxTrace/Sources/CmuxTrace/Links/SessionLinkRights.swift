public import Foundation

/// The explicit permission mode used for an app launch.
public enum SessionLinkRights: String, Sendable, Hashable, Codable, CaseIterable {
    case asksFirst
    case withoutAsking

    /// Reads retired narrow modes as asking first.
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = value == "withoutAsking" ? .withoutAsking : .asksFirst
    }

    /// Maps the chosen mode directly to the provider's launch options.
    public func options(for provider: SessionProvider) -> [String] {
        switch (self, provider) {
        case (.asksFirst, .claude): ["--permission-mode", "manual"]
        case (.asksFirst, .codex): ["--sandbox", "read-only", "--ask-for-approval", "on-request"]
        case (.withoutAsking, .claude): ["--dangerously-skip-permissions"]
        case (.withoutAsking, .codex): ["--dangerously-bypass-approvals-and-sandbox"]
        }
    }
}
