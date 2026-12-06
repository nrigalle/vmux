extension Workflow {
    /// Blocks a false condition skips: those strictly after it, up to but excluding its rejoin block
    /// (to the end when it has none or the rejoin block is missing).
    /// - Parameters:
    ///   - conditionID: The condition block.
    ///   - skipToBlockID: Its rejoin block.
    public func blocksSkipped(byCondition conditionID: String, skipTo skipToBlockID: String?) -> [String] {
        guard let start = index(ofBlock: conditionID) else { return [] }
        let stop = skipToBlockID.flatMap(index(ofBlock:)) ?? blocks.count
        guard stop > start + 1 else { return [] }
        return blocks[(start + 1)..<stop].map(\.id)
    }

    /// Blocks an iteration of `loop` runs again: from its target through the loop itself.
    public func blocksInLoop(_ loop: LoopBlock) -> [String] {
        guard let target = loop.loopBackToBlockID.flatMap(index(ofBlock:)), let loopIndex = index(ofBlock: loop.id), loopIndex > target else {
            return []
        }
        return blocks[target...loopIndex].map(\.id)
    }
}
