extension OpenAICostCalculator {
    /// Prices every bucket; a bucket that cannot be priced, or only as a lower bound, marks its day and the total partial.
    public func price(_ buckets: OpenAIUsageBuckets) -> PricedUsage {
        var result = PricedUsage()
        for (key, usage) in buckets.usage {
            let priced = cost(of: usage, model: key.model, requestClass: key.requestClass, at: key.day.utcStart)
            result.add(usd: priced?.usd, isExact: priced?.isExact ?? true, tokens: TokenTotals(usage), on: key.day.local)
        }
        result.responseCount = buckets.requestCount
        return result
    }
}
