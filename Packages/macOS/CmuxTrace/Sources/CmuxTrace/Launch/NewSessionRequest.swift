public import Foundation

/// Everything the New session sheet collects, turned into CLI launches in a workspace's folder.
public struct NewSessionRequest: Sendable, Hashable {
    /// Largest number of sessions started at once.
    public static let maxSessionCount = 8

    /// The CLI to start.
    public var provider: SessionProvider
    /// Name of the session; several sessions are numbered after it. Blank lets the agent title them.
    public var name: String
    /// Folder the sessions start in, the workspace's folder.
    public var folder: String
    /// Model id, nil for the account default.
    public var model: String?
    /// Reasoning effort, nil for the model's default.
    public var effort: String?
    /// Permissions of the sessions; for Codex only bypass has a flag.
    public var permissionMode: ClaudePermissionMode
    /// Sessions to start, 1 through ``maxSessionCount``.
    public var count: Int
    /// First prompt, passed as an argument so the CLI receives it whole; blank for none.
    public var prompt: String

    /// Creates a request.
    public init(
        provider: SessionProvider,
        name: String = "",
        folder: String,
        model: String? = nil,
        effort: String? = nil,
        permissionMode: ClaudePermissionMode = .bypassPermissions,
        count: Int = 1,
        prompt: String = ""
    ) {
        self.provider = provider
        self.name = name
        self.folder = folder
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.count = count
        self.prompt = prompt
    }

    /// One launch per requested session.
    ///
    /// Claude sessions get their id (`--session-id`) and name (`--name`) up front, so the app can
    /// name them before their transcript exists. Codex picks its own id; the app names those once
    /// cmux reports which session runs in the terminal.
    /// - Parameter makeID: Source of Claude session ids.
    public func launches(makeID: () -> UUID = UUID.init) -> [AgentLaunch] {
        let count = min(max(self.count, 1), Self.maxSessionCount)
        let baseName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...count).map { number in
            let title = baseName.isEmpty ? nil : (count > 1 ? "\(baseName) \(number)" : baseName)
            switch provider {
            case .claude:
                let id = makeID().uuidString.lowercased()
                // The `=` form keeps a name starting with a dash from reading as an option.
                let naming = ["--session-id", id] + (title.map { ["--name=\($0)"] } ?? [])
                return AgentLaunch(
                    provider: .claude,
                    arguments: naming + options,
                    workingDirectory: folder,
                    title: title,
                    sessionID: SessionID(provider: .claude, nativeID: id)
                )
            case .codex:
                return AgentLaunch(provider: .codex, arguments: options, workingDirectory: folder, title: title)
            }
        }
    }

    /// Model, effort and permissions, then the prompt, shared by every session of the request.
    private var options: [String] {
        var arguments: [String] = []
        switch provider {
        case .claude:
            if let model { arguments += ["--model", model] }
            if let effort, !effort.isEmpty { arguments += ["--effort", effort] }
            arguments += permissionMode.claudeArguments
        case .codex:
            arguments += AgentLaunch.codexStartupOverrides
            if let model { arguments += ["--model", model] }
            if let effort, !effort.isEmpty { arguments += ["-c", "model_reasoning_effort=\"\(effort)\""] }
            arguments += permissionMode.codexArguments
        }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrompt.isEmpty {
            // A prompt starting with a dash would otherwise be read as an option.
            if trimmedPrompt.hasPrefix("-") { arguments.append("--") }
            arguments.append(trimmedPrompt)
        }
        return arguments
    }
}
