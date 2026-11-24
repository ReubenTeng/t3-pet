import Foundation
import Testing
@testable import T3PetCore

let usageFixtures = Bundle.module.resourceURL!.appendingPathComponent("Fixtures")

struct PricingTests {
    @Test func usesProviderAliasesAndDateSuffixes() throws {
        let pricing = try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json"))
        let counts = TokenCounts(input: 10, output: 5, cacheRead: 20, cacheWrite: 30)
        let cost = try #require(pricing.cost(model: "claude-opus-5-5", tokens: counts))
        #expect(abs(cost - 0.0003725) < 0.000000001)
        #expect(pricing.cost(model: "anthropic/claude-opus-5-5", tokens: counts) == cost)
        #expect(pricing.cost(model: "claude-opus-5-5-20261124", tokens: counts) == cost)
        #expect(pricing.cost(model: "gpt-5.5", tokens: counts) != nil)
        #expect(pricing.cost(model: "unknown-fixture-model", tokens: counts) == nil)
    }

    @Test func loadsRatesFromLiveFileShape() throws {
        try withTemporaryDirectory { folder in
            let file = folder.appendingPathComponent("rates.json")
            try Data(#"{"fetchedAtMs":123,"document":{"model":{"input_cost_per_token":0.5}}}"#.utf8).write(to: file)
            let pricing = try Pricing(ratesFile: file)
            let cost = pricing.cost(model: "model", tokens: TokenCounts(input: 2, output: 0, cacheRead: 0, cacheWrite: 0))
            #expect(cost == 1)
        }
    }
}
