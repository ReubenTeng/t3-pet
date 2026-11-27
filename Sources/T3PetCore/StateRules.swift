import Foundation

public enum StateRules {
    public static let staleInterval: TimeInterval = 2 * 3600

    public static func nextWaitingThread(in threads: [ThreadSummary]) -> ThreadSummary? {
        threads.lazy.filter { $0.state == .needsInput }.min { lhs, rhs in
            (lhs.updatedAt, lhs.id) < (rhs.updatedAt, rhs.id)
        }
    }

    public static func finishedThreads(previous: PetSnapshot?, current: PetSnapshot) -> [ThreadSummary] {
        guard let previous, previous.source == .ok, current.source == .ok,
              previous.t3PID == current.t3PID else { return [] }
        let running = Set(previous.threads.lazy.filter { $0.state == .running }.map(\.id))
        return current.threads.filter { ($0.state == .ready || $0.state == .blocked) && running.contains($0.id) }
    }

    public static func state(of row: ThreadRow, now: Date, t3Running: Bool) -> (ThreadState, stale: Bool) {
        if row.hasPendingRequest || row.latestRunStatus == .waiting { return (.needsInput, false) }
        let visitedAt = row.lastVisitedAt ?? .distantPast
        switch row.latestRunStatus {
        case .failed where visitedAt <= (row.latestRunCompletedAt ?? .distantFuture):
            return (.blocked, false)
        case .completed where visitedAt < (row.latestRunCompletedAt ?? .distantPast):
            return (.ready, false)
        case let status? where status.isActive && t3Running:
            return now.timeIntervalSince(row.updatedAt) > staleInterval ? (.idle, true) : (.running, false)
        default:
            return (.idle, false)
        }
    }

    public static func summarize(_ rows: [ThreadRow], now: Date, t3Running: Bool) -> [ThreadSummary] {
        summarizeWork(rows, now: now, t3Running: t3Running).threads
    }

    private static func summarizeWork(_ rows: [ThreadRow], now: Date, t3Running: Bool)
        -> (threads: [ThreadSummary], hasRunningWork: Bool) {
        let visible = rows.filter { ($0.snoozedUntil ?? .distantPast) <= now }
        var childStates: [String: ThreadState] = [:]
        for row in visible where row.isSubagent {
            guard let root = row.rootThreadId else { continue }
            // A subagent's result goes to its parent agent, not to the user. Only states
            // that are live for the user (needs input, running) roll up; ready and blocked
            // would otherwise stick for ever, because users do not visit subagent threads.
            let childState = state(of: row, now: now, t3Running: t3Running).0
            guard childState == .needsInput || childState == .running else { continue }
            childStates[root] = max(childStates[root] ?? .idle, childState)
        }
        var hasRunningWork = false
        var threads: [ThreadSummary] = []
        for row in visible where !row.isSubagent {
            let (ownState, stale) = state(of: row, now: now, t3Running: t3Running)
            let childState = childStates[row.id] ?? .idle
            let rolledUp = max(ownState, childState)
            if ownState == .running || childState == .running { hasRunningWork = true }
            threads.append(ThreadSummary(id: row.id, title: row.title, projectName: row.projectName,
                                         state: rolledUp, fromSubagent: rolledUp > ownState,
                                         isStale: stale, updatedAt: row.updatedAt))
        }
        threads.sort {
            $0.state == $1.state ? $0.updatedAt > $1.updatedAt : $0.state > $1.state
        }
        return (threads, hasRunningWork)
    }

    public static func snapshot(rows: [ThreadRow], now: Date, source: SourceStatus, t3PID: Int32? = nil) -> PetSnapshot {
        let (threads, hasRunningWork) = summarizeWork(rows, now: now, t3Running: source == .ok)
        let petState: ThreadState = switch source {
        case .ok where threads.first?.state == .ready && hasRunningWork: .running
        case .ok: threads.first?.state ?? .idle
        case .t3NotRunning: .sleeping
        case .error: .blocked
        }
        return PetSnapshot(threads: threads, petState: petState,
                           needsInputCount: threads.filter { $0.state == .needsInput }.count, source: source, t3PID: t3PID)
    }
}
