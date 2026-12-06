/// Up to ``concurrency`` Claude sessions draining a list, each item judged; answers keep list order.
public struct PoolBlock: Sendable, Hashable {
    /// Fewest sessions a pool runs at once.
    public static let minConcurrency = 1
    /// Most sessions a pool runs at once.
    public static let maxConcurrency = 20

    /// Block id, unique in the workflow.
    public var id: String
    /// Display name.
    public var name: String
    /// The list: a variable name, a `${...}` template, or a file in the workflow folder.
    public var listVar: String
    /// Variable bound to the current item while its prompt is interpolated.
    public var itemVar: String
    /// Sessions running at once, kept within ``minConcurrency`` and ``maxConcurrency``.
    public var concurrency: Int
    /// Prompt run per item, interpolated with bare variables.
    public var prompt: String
    /// Model of each session.
    public var model: ModelChoice
    /// Reasoning effort of each session.
    public var effort: EffortLevel
    /// Variable receiving the joined answers, or nil.
    public var outputVar: String?
    /// Agent that drains the list: its conversation when the pool runs one session at a time, else one
    /// numbered copy of it per concurrent session. Nil runs a session per item with ``model`` and ``effort``.
    public var agentID: String?

    /// Creates a pool.
    /// - Parameters:
    ///   - id: Block id.
    ///   - name: Display name.
    ///   - listVar: List source.
    ///   - itemVar: Item variable.
    ///   - concurrency: Sessions at once.
    ///   - prompt: Prompt per item.
    ///   - model: Model.
    ///   - effort: Effort.
    ///   - outputVar: Output variable.
    ///   - agentID: Agent that drains the list, nil for inline Claude settings.
    public init(
        id: String,
        name: String,
        listVar: String,
        itemVar: String,
        concurrency: Int,
        prompt: String,
        model: ModelChoice,
        effort: EffortLevel,
        outputVar: String?,
        agentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.listVar = listVar
        self.itemVar = itemVar
        self.concurrency = concurrency
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.outputVar = outputVar
        self.agentID = agentID
    }

    /// `value` rounded like `Math.round` and kept within the concurrency bounds; non-finite gives the minimum.
    public static func clampedConcurrency(_ value: Double) -> Int {
        let rounded = value.javaScriptRounded
        guard rounded.isFinite else { return minConcurrency }
        return Int(Swift.max(Double(minConcurrency), Swift.min(Double(maxConcurrency), rounded)))
    }

    /// The block's failure reason when some items were not judged a success, such as
    /// `2/10 pool workers failed: #3: reason · #7: reason` (item numbers from 1, in failure order).
    /// - Parameters:
    ///   - failures: Failed items as zero-based index and reason.
    ///   - itemCount: Items in the list.
    public static func failureSummary(failures: [(index: Int, reason: String)], itemCount: Int) -> String {
        let details = failures.map { "#\($0.index + 1): \($0.reason)" }.joined(separator: " · ")
        return "\(failures.count)/\(itemCount) pool workers failed: \(details)"
    }
}
