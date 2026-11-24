import Foundation
import Testing
@testable import T3PetCore

struct ContextUsageTests {
    @Test func latestProviderThreadDecidesTheWarning() {
        let now = Date(timeIntervalSince1970: 100_000)
        func thread(_ root: String, _ id: String, _ delta: TimeInterval, _ used: Int, _ max: Int = 100) -> ProviderThreadContext {
            ProviderThreadContext(threadID: root, providerThreadID: id, updatedAt: now + delta,
                                  usedTokens: used, maxTokens: max)
        }
        let threads = [thread("shown", "older", -10, 99), thread("shown", "newer", 0, 85),
                       thread("below", "newer", 0, 799, 1000), thread("below", "older", -10, 99),
                       thread("threshold", "latest", 0, 80),
                       thread("missing", "older", -10, 98), thread("missing", "newer", 0, 0, 0),
                       thread("tie", "a", 0, 10), thread("tie", "b", 0, 94)]
        #expect(ProviderThreadContext.latestWarnings(threads) == ["shown": 85, "threshold": 80, "tie": 94])
    }
}
