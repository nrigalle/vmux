/// One model of LiteLLM's `model_prices_and_context_window.json`, prices in USD per token.
///
/// Only the fields this app prices with are decoded; any other field, or a field of the wrong type,
/// is ignored so one odd entry never rejects the table.
struct LiteLLMPriceEntry: Decodable, Sendable {
    let provider: String?
    let input: Double?
    let output: Double?
    let cacheRead: Double?
    let cacheWrite5m: Double?
    let cacheWrite1h: Double?
    let inputAbove272k: Double?
    let outputAbove272k: Double?
    let cacheReadAbove272k: Double?

    private enum CodingKeys: String, CodingKey {
        case provider = "litellm_provider"
        case input = "input_cost_per_token"
        case output = "output_cost_per_token"
        case cacheRead = "cache_read_input_token_cost"
        case cacheWrite5m = "cache_creation_input_token_cost"
        case cacheWrite1h = "cache_creation_input_token_cost_above_1hr"
        case inputAbove272k = "input_cost_per_token_above_272k_tokens"
        case outputAbove272k = "output_cost_per_token_above_272k_tokens"
        case cacheReadAbove272k = "cache_read_input_token_cost_above_272k_tokens"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try? container.decodeIfPresent(String.self, forKey: .provider)
        input = Self.price(container, .input)
        output = Self.price(container, .output)
        cacheRead = Self.price(container, .cacheRead)
        cacheWrite5m = Self.price(container, .cacheWrite5m)
        cacheWrite1h = Self.price(container, .cacheWrite1h)
        inputAbove272k = Self.price(container, .inputAbove272k)
        outputAbove272k = Self.price(container, .outputAbove272k)
        cacheReadAbove272k = Self.price(container, .cacheReadAbove272k)
    }

    /// A per-token price as USD per million tokens, nil unless finite and positive.
    private static func price(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        guard let value = try? container.decodeIfPresent(Double.self, forKey: key), value.isFinite, value > 0 else { return nil }
        return (value * 1_000_000 * 1_000_000).rounded() / 1_000_000
    }
}
