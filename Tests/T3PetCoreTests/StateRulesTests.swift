import Foundation
import Testing
@testable import T3PetCore

struct StateRulesTests {
    let now = Date(timeIntervalSince1970: 100_000)

    func row(
        _ id: String = "thread", status: RunStatus? = nil, completedAt: Date? = nil,
        visitedAt: Date? = nil, updatedAt: Date? = nil, snoozedUntil: Date? = nil,
        root: String? = nil, pending: Bool = false
    ) -> ThreadRow {
        ThreadRow(id: id, projectId: nil, projectName: nil, title: id, rootThreadId: root,
                  isSubagent: root != nil, lastVisitedAt: visitedAt, snoozedUntil: snoozedUntil,
                  updatedAt: updatedAt ?? now, latestRunStatus: status,
                  latestRunCompletedAt: completedAt, hasPendingRequest: pending)
    }

    func state(_ row: ThreadRow, running: Bool = true) -> ThreadState {
        StateRules.state(of: row, now: now, t3Running: running).0
    }

    @Test func pendingRequestIsNeedsInput() {
        #expect(state(row(status: .completed, pending: true)) == .needsInput)
    }

    @Test func waitingRunIsNeedsInput() {
        #expect(state(row(status: .waiting)) == .needsInput)
    }

    @Test func nextWaitingThreadUsesOldestUpdateThenID() {
        let threads = StateRules.summarize([
            row("later", status: .waiting),
            row("z", status: .waiting, updatedAt: now - 60),
            row("a", status: .waiting, updatedAt: now - 60),
            row("oldest", status: .running, updatedAt: now - 120),
        ], now: now, t3Running: true)
        #expect(StateRules.nextWaitingThread(in: threads)?.id == "a")
        #expect(StateRules.nextWaitingThread(in: threads.filter { $0.state == .running }) == nil)
    }

    @Test func failedUnvisitedIsBlocked() {
        #expect(state(row(status: .failed, completedAt: now, visitedAt: now - 3600)) == .blocked)
        #expect(state(row(status: .failed, completedAt: now, visitedAt: now + 300)) == .idle)
    }

    @Test func activeRunIsRunning() {
        for status in [RunStatus.queued, .preparing, .starting, .running] {
            #expect(state(row(status: status)) == .running)
        }
    }

    @Test func completedUnreadIsReady() {
        #expect(state(row(status: .completed, completedAt: now)) == .ready)
        #expect(state(row(status: .completed, completedAt: now, visitedAt: now + 60)) == .idle)
    }

    @Test func staleRunIsIdle() {
        let stale = StateRules.state(of: row(status: .running, updatedAt: now - 7201), now: now, t3Running: true)
        #expect(stale.0 == .idle && stale.stale)
        let active = StateRules.state(of: row(status: .running, updatedAt: now - 7140), now: now, t3Running: true)
        #expect(active.0 == .running && !active.stale)
    }

    @Test func t3NotRunningIgnoresActive() {
        #expect(state(row(status: .running), running: false) == .idle)
    }

    @Test func snoozedExcluded() {
        let rows = [row("future", snoozedUntil: now + 3600), row("past", snoozedUntil: now - 3600)]
        #expect(StateRules.summarize(rows, now: now, t3Running: true).map(\.id) == ["past"])
    }

    @Test func subagentRollsUpToRoot() {
        let rows = [row("root"), row("child", root: "root", pending: true)]
        let threads = StateRules.summarize(rows, now: now, t3Running: true)
        #expect(threads.count == 1)
        #expect(threads.first?.id == "root")
        #expect(threads.first?.state == .needsInput)
        #expect(threads.first?.fromSubagent == true)
    }

    @Test func finishedSubagentDoesNotHideRunningParent() {
        let rows = [row("root", status: .running),
                    row("done", status: .completed, completedAt: now, root: "root"),
                    row("failed", status: .failed, completedAt: now, root: "root")]
        let thread = StateRules.summarize(rows, now: now, t3Running: true).first
        #expect(thread?.state == .running)
        #expect(thread?.fromSubagent == false)
    }

    @Test func runningSubagentMakesIdleParentRunning() {
        let rows = [row("root"), row("child", status: .running, root: "root")]
        let thread = StateRules.summarize(rows, now: now, t3Running: true).first
        #expect(thread?.state == .running)
        #expect(thread?.fromSubagent == true)
    }

    @Test func aggregatePriority() {
        let rows = [row("running", status: .running), row("ready", status: .completed, completedAt: now),
                    row("blocked", status: .failed, completedAt: now)]
        #expect(StateRules.snapshot(rows: rows, now: now, source: .ok).petState == .blocked)
        let snapshot = StateRules.snapshot(rows: rows + [row("pending", pending: true)], now: now, source: .ok)
        #expect(snapshot.petState == .needsInput)
        #expect(snapshot.needsInputCount == 1)
    }

    @Test func sourceNotRunningIsSleeping() {
        #expect(StateRules.snapshot(rows: [row()], now: now, source: .t3NotRunning).petState == .sleeping)
    }

    @Test func sourceErrorIsBlocked() {
        #expect(StateRules.snapshot(rows: [row(pending: true)], now: now, source: .error("x")).petState == .blocked)
    }
}
