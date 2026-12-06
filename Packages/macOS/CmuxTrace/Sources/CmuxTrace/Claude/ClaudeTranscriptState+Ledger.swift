extension ClaudeTranscriptState {
    /// Records the open response in its bucket and clears it.
    /// - Returns: The response settled, nil when none was open.
    @discardableResult
    mutating func settleOpenResponse(using context: ClaudeTranscriptContext) -> OpenResponse? {
        guard let response = openResponse else { return nil }
        context.record(response, own: &own, replayed: &replayed)
        openResponse = nil
        return response
    }

    /// The transcript's usage, including its still-open response.
    ///
    /// Replayed history only counts when the file has no usage of its own, which is the case of a
    /// transcript copied from elsewhere rather than resumed.
    public func usage(using context: ClaudeTranscriptContext) -> ClaudeUsageBuckets {
        var ownBuckets = own
        var replayedBuckets = replayed
        if let openResponse {
            context.record(openResponse, own: &ownBuckets, replayed: &replayedBuckets)
        }
        return ownBuckets.isEmpty ? replayedBuckets : ownBuckets
    }
}
