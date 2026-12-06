extension ClaudeTokenRates {
    /// Whether every price matches `other` within a millionth of a dollar per million tokens.
    func isClose(to other: ClaudeTokenRates) -> Bool {
        zip(components, other.components).allSatisfy { abs($0 - $1) < 1e-6 }
    }

    /// Whether moving to `other` changes no price by more than ``RateCardMerger/maxRatio``.
    func isPlausibleChange(to other: ClaudeTokenRates) -> Bool {
        zip(components, other.components).allSatisfy { old, new in
            new <= old * RateCardMerger.maxRatio && new >= old / RateCardMerger.maxRatio
        }
    }

    private var components: [Double] {
        [input, output, cacheRead, cacheWrite5m, cacheWrite1h]
    }
}
