import Foundation

public struct LimitWarningPeriod {
    private let resetsAt: Date?
    private let notified: Bool

    public static func evaluate(_ window: LimitWindow, previous: LimitWarningPeriod?, enabled: Bool)
        -> (period: LimitWarningPeriod, shouldNotify: Bool) {
        let alreadyNotified = previous?.resetsAt == window.resetsAt && previous?.notified == true
            && window.usedPercent >= 80
        let shouldNotify = enabled && window.usedPercent >= 90 && !alreadyNotified
        return (LimitWarningPeriod(resetsAt: window.resetsAt, notified: alreadyNotified || shouldNotify), shouldNotify)
    }
}
