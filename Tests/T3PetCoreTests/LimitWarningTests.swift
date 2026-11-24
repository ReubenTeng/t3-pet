import Foundation
import Testing
@testable import T3PetCore

struct LimitWarningTests {
    @Test func warnsOncePerWindowUnlessRearmed() {
        let reset = Date(timeIntervalSince1970: 100_000)
        let newReset = reset + 604_800
        func check(_ used: Double, _ resetsAt: Date?, previous: LimitWarningPeriod? = nil, enabled: Bool = true)
            -> (period: LimitWarningPeriod, shouldNotify: Bool) {
            LimitWarningPeriod.evaluate(LimitWindow(name: "Weekly", usedPercent: used, resetsAt: resetsAt),
                                        previous: previous, enabled: enabled)
        }
        let first = check(90, reset)
        #expect(first.shouldNotify)
        #expect(!check(94, reset, previous: first.period).shouldNotify)
        let new = check(91, newReset, previous: first.period)
        #expect(new.shouldNotify)
        let at80 = check(80, newReset, previous: new.period)
        #expect(!check(91, newReset, previous: at80.period).shouldNotify)
        let below80 = check(79.9, newReset, previous: new.period)
        #expect(!below80.shouldNotify)
        #expect(check(91, newReset, previous: below80.period).shouldNotify)

        let disabled = check(95, nil, enabled: false)
        #expect(!disabled.shouldNotify)
        let enabled = check(95, nil, previous: disabled.period)
        #expect(enabled.shouldNotify)
        #expect(!check(96, nil, previous: enabled.period).shouldNotify)
    }
}
