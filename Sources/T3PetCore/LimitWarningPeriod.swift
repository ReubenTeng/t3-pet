import Foundation

public struct LimitWarningPeriod {
    private let resetsAt: Date?
    private let notified: Bool

    package static func retaining(_ periods: [String: LimitWarningPeriod], windows: [LimitWindow], now: Date)
        -> [String: LimitWarningPeriod] {
        let present = Set(windows.map(\.name))
        return periods.filter { name, period in
            present.contains(name) || period.resetsAt.map { $0 > now } == true
        }
    }

    public static func evaluate(_ window: LimitWindow, previous: LimitWarningPeriod?, enabled: Bool)
        -> (period: LimitWarningPeriod, shouldNotify: Bool) {
        let samePeriod = switch (previous?.resetsAt, window.resetsAt) {
        case let (old?, new?): abs(old.timeIntervalSince(new)) <= 60
        case (nil, nil): true
        default: false
        }
        let alreadyNotified = samePeriod && previous?.notified == true && window.usedPercent >= 80
        let shouldNotify = enabled && window.usedPercent >= 90 && !alreadyNotified
        return (LimitWarningPeriod(resetsAt: window.resetsAt, notified: alreadyNotified || shouldNotify), shouldNotify)
    }
}
