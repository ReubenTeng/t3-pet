import Foundation

public struct Pricing: Sendable {
    private struct Rate: Sendable {
        let input, output, cacheRead, cacheWrite: Double?

        func cost(_ tokens: TokenCounts) -> Double? {
            var result = 0.0
            for (count, rate) in [(tokens.input, input), (tokens.output, output),
                                  (tokens.cacheRead, cacheRead), (tokens.cacheWrite, cacheWrite)] where count > 0 {
                guard let rate else { return nil }
                result += Double(count) * rate
            }
            return result
        }
    }

    private let rates: [String: Rate]

    init() { rates = [:] }

    public init(ratesFile: URL) throws {
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: ratesFile)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let document = object["document"] as? [String: Any] ?? object
        rates = document.compactMapValues { value in
            guard let fields = value as? [String: Any] else { return nil }
            let rate = Rate(input: fields["input_cost_per_token"] as? Double,
                            output: fields["output_cost_per_token"] as? Double,
                            cacheRead: fields["cache_read_input_token_cost"] as? Double,
                            cacheWrite: fields["cache_creation_input_token_cost"] as? Double)
            if rate.input == nil && rate.output == nil && rate.cacheRead == nil && rate.cacheWrite == nil { return nil }
            return rate
        }
    }

    public func cost(model: String, tokens: TokenCounts) -> Double? {
        let rate = findRate(model) ?? model.range(of: #"-[0-9]{8}$"#, options: .regularExpression)
            .flatMap { findRate(String(model[..<$0.lowerBound])) }
        return rate?.cost(tokens)
    }

    private func findRate(_ model: String) -> Rate? {
        rates[model] ?? rates["anthropic/\(model)"] ?? rates["openai/\(model)"] ?? rates["gemini/\(model)"]
    }
}
