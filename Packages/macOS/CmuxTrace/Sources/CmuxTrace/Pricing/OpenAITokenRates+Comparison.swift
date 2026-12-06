extension OpenAITokenRates {
    /// Whether every price matches `other` within a millionth of a dollar per million tokens.
    func isClose(to other: OpenAITokenRates) -> Bool {
        zip(components, other.components).allSatisfy { abs($0 - $1) < 1e-6 }
    }

    /// Whether moving to `other` changes no price by more than ``RateCardMerger/maxRatio``.
    func isPlausibleChange(to other: OpenAITokenRates) -> Bool {
        zip(components, other.components).allSatisfy { old, new in
            new <= old * RateCardMerger.maxRatio && new >= old / RateCardMerger.maxRatio
        }
    }

    private var components: [Double] {
        [input, cachedInput, output]
    }
}

extension Optional where Wrapped == OpenAITokenRates {
    /// Whether both are absent or both match.
    func isClose(to other: OpenAITokenRates?) -> Bool {
        switch (self, other) {
        case (nil, nil): return true
        case let (lhs?, rhs?): return lhs.isClose(to: rhs)
        default: return false
        }
    }
}
