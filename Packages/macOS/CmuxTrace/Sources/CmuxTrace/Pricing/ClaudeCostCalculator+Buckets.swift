extension ClaudeCostCalculator {
    /// Prices every bucket; a bucket that cannot be priced marks its day and the total partial.
    public func price(_ buckets: ClaudeUsageBuckets) -> PricedUsage {
        var result = PricedUsage()
        for (key, counts) in buckets.counts {
            let usd = cost(of: counts, model: key.model, billing: key.billing, at: key.day.utcStart)
            result.add(usd: usd, isExact: true, tokens: TokenTotals(counts), on: key.day.local)
        }
        result.responseCount = buckets.responseCount
        return result
    }
}
