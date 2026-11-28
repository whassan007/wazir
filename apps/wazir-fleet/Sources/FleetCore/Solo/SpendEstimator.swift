import Foundation

/// Planning estimates in USD, not provider invoices or a live pricing catalogue.
/// Input/output counts are unavailable, so rates assume 75% input and 25% output.
/// Tokens are split equally between recorded models. Local API fees exclude electricity
/// and hardware. Only explicitly local model identifiers qualify for a zero API fee.
public enum SpendEstimator {
    public struct Price: Sendable, Equatable {
        public let family: String
        public let inputUSDPerMillion: Double
        public let outputUSDPerMillion: Double

        public var blendedUSDPerMillion: Double {
            inputUSDPerMillion * 0.75 + outputUSDPerMillion * 0.25
        }
    }

    /// Deliberately rounded planning allowances, preserving Fleet's existing family rates.
    /// These are assumptions, not claims about current published vendor prices. Refresh
    /// them when calibrating estimates against invoices; cached tokens are not discounted.
    public static let priceTable: [Price] = [
        Price(family: "Opus", inputUSDPerMillion: 15, outputUSDPerMillion: 75),
        Price(family: "Sonnet", inputUSDPerMillion: 3, outputUSDPerMillion: 15),
        Price(family: "Haiku", inputUSDPerMillion: 1, outputUSDPerMillion: 5),
        Price(family: "GPT / Codex / reasoning", inputUSDPerMillion: 4, outputUSDPerMillion: 20),
        Price(family: "Gemini", inputUSDPerMillion: 2, outputUSDPerMillion: 14),
    ]

    /// Unrecognized or missing model names use the highest planning rate, never free.
    /// This is conservative relative to this table, not a guaranteed price ceiling.
    public static let unknownCloudRatePerMillion: Double = 30

    public static func estimateCostUSD(tokens: Int, models: [String]) -> Double {
        guard tokens > 0 else { return 0 }
        guard !models.isEmpty else {
            return Double(tokens) / 1_000_000 * unknownCloudRatePerMillion
        }
        let perModel = Double(tokens) / Double(models.count)
        return models.reduce(0) { $0 + perModel / 1_000_000 * blendedRatePerMillion(model: $1) }
    }

    public static func blendedRatePerMillion(model: String) -> Double {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["local:", "local/", "ollama:", "ollama/", "mlx:", "mlx/", "llamacpp:", "llamacpp/", "self-hosted:"].contains(where: m.hasPrefix) {
            return 0
        }
        let family: String
        if m.contains("opus") { family = "Opus" }
        else if m.contains("sonnet") { family = "Sonnet" }
        else if m.contains("haiku") { family = "Haiku" }
        else if m.contains("gpt-") || m.contains("codex") || m.hasPrefix("o3") || m.hasPrefix("o4") {
            family = "GPT / Codex / reasoning"
        } else if m.contains("gemini") { family = "Gemini" }
        else { return unknownCloudRatePerMillion }
        return priceTable.first { $0.family == family }?.blendedUSDPerMillion ?? unknownCloudRatePerMillion
    }
}
