/// What the concurrent drains of a pool block share: the next unclaimed item, the answers in list order,
/// the items not judged a success in the order their verdicts came, and the judge turn.
struct PoolProgress {
    /// Answers by item position; an item keeps an empty answer until its session answers.
    private(set) var answers: [String]
    /// Items whose verdict was not a success, zero-based, in verdict order.
    private(set) var failures: [(index: Int, reason: String)] = []
    /// One judgement at a time across the drains.
    var judgeTurns = JudgeTurnQueue()
    private var nextIndex = 0

    /// Creates the progress of a list of `itemCount` items, none claimed.
    init(itemCount: Int) {
        answers = Array(repeating: "", count: itemCount)
    }

    /// Hands out the next unclaimed item's position, nil once every item was claimed.
    mutating func claimNextItem() -> Int? {
        guard nextIndex < answers.count else { return nil }
        defer { nextIndex += 1 }
        return nextIndex
    }

    /// Stores the answer of the item at `index`.
    mutating func record(answer: String, at index: Int) {
        answers[index] = answer
    }

    /// Notes that the item at `index` was not judged a success.
    mutating func recordFailure(at index: Int, reason: String) {
        failures.append((index, reason))
    }
}
