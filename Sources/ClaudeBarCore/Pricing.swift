import Foundation

/// Per-model prices and context limits, used to turn cumulative token counts
/// into a rough dollar figure and a context-window percentage.
///
/// Prices are USD per million tokens. This is the one table that goes stale as
/// Anthropic changes pricing, so it's overridable from config and the cost is
/// always presented as an estimate, never billed truth.
public struct ModelPricing: Equatable {
    public let inputPerM: Double
    public let outputPerM: Double
    public let cacheReadPerM: Double
    public let cacheWritePerM: Double
    public let contextLimit: Int

    public init(inputPerM: Double, outputPerM: Double,
                cacheReadPerM: Double, cacheWritePerM: Double, contextLimit: Int) {
        self.inputPerM = inputPerM
        self.outputPerM = outputPerM
        self.cacheReadPerM = cacheReadPerM
        self.cacheWritePerM = cacheWritePerM
        self.contextLimit = contextLimit
    }
}

public enum Pricing {
    /// Default context limit when the model is unknown.
    public static let defaultContextLimit = 200_000

    /// Matched by substring against the model id (e.g. "claude-opus-5"), longest
    /// key first, so "opus" and "sonnet" resolve without needing exact ids.
    public static let table: [String: ModelPricing] = [
        "opus":   ModelPricing(inputPerM: 15, outputPerM: 75, cacheReadPerM: 1.5,  cacheWritePerM: 18.75, contextLimit: 200_000),
        "sonnet": ModelPricing(inputPerM: 3,  outputPerM: 15, cacheReadPerM: 0.3,  cacheWritePerM: 3.75,  contextLimit: 200_000),
        "haiku":  ModelPricing(inputPerM: 0.8, outputPerM: 4, cacheReadPerM: 0.08, cacheWritePerM: 1.0,   contextLimit: 200_000),
    ]

    public static func pricing(for model: String?, overrides: [String: ModelPricing] = [:]) -> ModelPricing? {
        guard let model = model?.lowercased() else { return nil }
        let all = table.merging(overrides) { _, override in override }
        // Longest key first so a more specific match wins.
        for key in all.keys.sorted(by: { $0.count > $1.count }) where model.contains(key) {
            return all[key]
        }
        return nil
    }

    public static func contextLimit(for model: String?, overrides: [String: ModelPricing] = [:]) -> Int {
        pricing(for: model, overrides: overrides)?.contextLimit ?? defaultContextLimit
    }

    /// Estimated cost in USD for the cumulative buckets of a session.
    public static func cost(_ usage: Usage, overrides: [String: ModelPricing] = [:]) -> Double? {
        guard let p = pricing(for: usage.model, overrides: overrides) else { return nil }
        return Double(usage.inputTotal)      / 1_000_000 * p.inputPerM
             + Double(usage.outputTotal)     / 1_000_000 * p.outputPerM
             + Double(usage.cacheReadTotal)  / 1_000_000 * p.cacheReadPerM
             + Double(usage.cacheWriteTotal) / 1_000_000 * p.cacheWritePerM
    }
}
