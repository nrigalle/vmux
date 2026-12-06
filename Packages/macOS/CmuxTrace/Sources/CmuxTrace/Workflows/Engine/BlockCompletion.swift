/// How a block that ended well ended; only a loop evaluator's LOOP_DONE changes what runs next.
enum BlockCompletion: Sendable {
    /// The block succeeded; from a loop evaluator, a request for another iteration.
    case success
    /// A loop evaluator reported its goal met.
    case loopDone
}
