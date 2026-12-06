import CmuxTrace
import Foundation

/// A block kind's icon, name and one-line description, for the canvas, the library and inspectors.
struct WorkflowBlockStyle {
    let kind: WorkflowBlockKind

    /// SF Symbol of the kind, drawn monochrome.
    var systemImage: String {
        switch kind {
        case .worker: return "terminal"
        case .parallel: return "arrow.triangle.branch"
        case .loop: return "arrow.clockwise"
        case .script: return "chevron.left.forwardslash.chevron.right"
        case .http: return "network"
        case .file: return "doc"
        case .condition: return "signpost.right"
        case .wait: return "clock"
        case .reduce: return "sum"
        case .llm: return "sparkles"
        case .evaluator: return "checkmark.seal"
        case .map: return "list.bullet"
        case .pool: return "person.3"
        case .approval: return "hand.raised"
        case .input: return "tablecells"
        case .message: return "paperplane"
        }
    }

    /// Name of the kind.
    var name: String {
        switch kind {
        case .worker: return String(localized: "trace.block.agentTask", defaultValue: "Agent task", bundle: .module)
        case .parallel: return String(localized: "trace.block.parallel", defaultValue: "Parallel", bundle: .module)
        case .loop: return String(localized: "trace.block.repeat", defaultValue: "Repeat", bundle: .module)
        case .script: return String(localized: "trace.block.script", defaultValue: "Script", bundle: .module)
        case .http: return String(localized: "trace.block.http", defaultValue: "HTTP request", bundle: .module)
        case .file: return String(localized: "trace.block.fileOperation", defaultValue: "File operation", bundle: .module)
        case .condition: return String(localized: "trace.block.condition", defaultValue: "Condition", bundle: .module)
        case .wait: return String(localized: "trace.block.wait", defaultValue: "Wait", bundle: .module)
        case .reduce: return String(localized: "trace.block.combine", defaultValue: "Combine list", bundle: .module)
        case .llm: return String(localized: "trace.block.singleResponse", defaultValue: "Single response", bundle: .module)
        case .evaluator: return String(localized: "trace.block.checkResult", defaultValue: "Check result", bundle: .module)
        case .map: return String(localized: "trace.block.forEachItem", defaultValue: "For each item", bundle: .module)
        case .pool: return String(localized: "trace.block.pool", defaultValue: "Worker pool", bundle: .module)
        case .approval: return String(localized: "trace.block.askApproval", defaultValue: "Ask for approval", bundle: .module)
        case .input: return String(localized: "trace.block.input", defaultValue: "Input table", bundle: .module)
        case .message: return String(localized: "trace.block.sendMessage", defaultValue: "Send message", bundle: .module)
        }
    }

    /// What the kind does, as an outcome, in the insertion picker.
    var summary: String {
        switch kind {
        case .worker: return String(localized: "trace.block.agentTask.summary", defaultValue: "An agent works until its task is done.", bundle: .module)
        case .parallel: return String(localized: "trace.block.parallel.summary2", defaultValue: "Run agents together, then combine results.", bundle: .module)
        case .loop: return String(localized: "trace.block.repeat.summary", defaultValue: "Go back to an earlier step until a goal is met.", bundle: .module)
        case .script: return String(localized: "trace.block.script.summary2", defaultValue: "Run a bash, sh, Python or Node script.", bundle: .module)
        case .http: return String(localized: "trace.block.http.summary2", defaultValue: "Send a request and keep the response.", bundle: .module)
        case .file: return String(localized: "trace.block.file.summary2", defaultValue: "Read or write a file in the run's folder.", bundle: .module)
        case .condition: return String(localized: "trace.block.condition.summary2", defaultValue: "Skip ahead when an expression is false.", bundle: .module)
        case .wait: return String(localized: "trace.block.wait.summary2", defaultValue: "Pause the run for a while.", bundle: .module)
        case .reduce: return String(localized: "trace.block.combine.summary", defaultValue: "Join a list, or merge it with an agent.", bundle: .module)
        case .llm: return String(localized: "trace.block.singleResponse.summary", defaultValue: "One agent reply, without checking it.", bundle: .module)
        case .evaluator: return String(localized: "trace.block.checkResult.summary", defaultValue: "Stop the run when a goal is not met.", bundle: .module)
        case .map: return String(localized: "trace.block.forEachItem.summary", defaultValue: "One agent reply per item of a list.", bundle: .module)
        case .pool: return String(localized: "trace.block.pool.summary2", defaultValue: "Agents share a list and take items in turn.", bundle: .module)
        case .approval: return String(localized: "trace.block.askApproval.summary", defaultValue: "Wait until you approve.", bundle: .module)
        case .input: return String(localized: "trace.block.input.summary2", defaultValue: "Wait for you to fill in a table.", bundle: .module)
        case .message: return String(localized: "trace.block.sendMessage.summary", defaultValue: "Message an existing agent.", bundle: .module)
        }
    }

    /// Other words that find the kind in the picker's search: former names and technical terms.
    var searchAliases: [String] {
        switch kind {
        case .worker: return ["worker", "agent", "claude", "codex", "session"]
        case .parallel: return ["parallel", "fan out", "merge"]
        case .loop: return ["loop", "repeat", "iterate"]
        case .script: return ["script", "bash", "python", "node", "shell"]
        case .http: return ["http", "request", "api", "fetch"]
        case .file: return ["file", "read", "write"]
        case .condition: return ["condition", "if", "branch", "skip"]
        case .wait: return ["wait", "delay", "sleep"]
        case .reduce: return ["reduce", "combine", "join", "merge"]
        case .llm: return ["llm", "prompt", "single", "response"]
        case .evaluator: return ["evaluator", "judge", "check", "gate"]
        case .map: return ["map", "each", "list"]
        case .pool: return ["pool", "workers", "queue"]
        case .approval: return ["approval", "approve", "review"]
        case .input: return ["input", "table", "form"]
        case .message: return ["message", "send", "inject", "reply", "talk"]
        }
    }
}
