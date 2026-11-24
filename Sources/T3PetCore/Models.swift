import Foundation

public enum ThreadState: Int, Comparable, Sendable {
    case sleeping = 0, idle, running, ready, blocked, needsInput

    public static func < (lhs: ThreadState, rhs: ThreadState) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum RunStatus: String, Sendable {
    case queued, preparing, starting, running, waiting, completed, failed, interrupted, cancelled

    public var isActive: Bool {
        switch self {
        case .queued, .preparing, .starting, .running: true
        default: false
        }
    }
}

public struct ThreadRow: Sendable {
    public let id: String
    public let projectId, projectName: String?
    public let title: String
    public let rootThreadId: String?
    public let isSubagent: Bool
    public let lastVisitedAt, snoozedUntil: Date?
    public let updatedAt: Date
    public let latestRunStatus: RunStatus?
    public let latestRunCompletedAt: Date?
    public let hasPendingRequest: Bool
}

public struct ThreadSummary: Identifiable, Equatable, Sendable {
    public let id, title: String
    public let projectName: String?
    public let state: ThreadState
    public let fromSubagent, isStale: Bool
    public let updatedAt: Date
}

public enum SourceStatus: Equatable, Sendable {
    case ok, t3NotRunning, error(String)
}

public struct PetSnapshot: Equatable, Sendable {
    public let threads: [ThreadSummary]
    public let petState: ThreadState
    public let needsInputCount: Int
    public let source: SourceStatus
    package let t3PID: Int32?
}

func parseISO8601(_ string: String?) -> Date? {
    guard let string else { return nil }
    return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string))
        ?? (try? Date.ISO8601FormatStyle().parse(string))
}
