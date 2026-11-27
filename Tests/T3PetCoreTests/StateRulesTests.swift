import Foundation
import Testing
@testable import T3Pet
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

    @Test func onlyRunningToReadyOrBlockedFinishesWithT3Running() {
        let previous = StateRules.snapshot(rows: [
            row("done", status: .running), row("failed", status: .running),
            row("still-running", status: .running), row("now-idle", status: .running),
            row("now-waiting", status: .running), row("was-waiting", status: .waiting),
        ], now: now, source: .ok)
        let rows = [
            row("done", status: .completed, completedAt: now), row("failed", status: .failed, completedAt: now),
            row("still-running", status: .running), row("now-idle"), row("now-waiting", status: .waiting),
            row("was-waiting", status: .completed, completedAt: now), row("new", status: .failed, completedAt: now),
        ]
        let current = StateRules.snapshot(rows: rows, now: now, source: .ok)
        let finished = StateRules.finishedThreads(previous: previous, current: current)
        #expect(finished.map(\.id) == ["failed", "done"])
        #expect(finished.map(\.state) == [.blocked, .ready])
        #expect(StateRules.finishedThreads(previous: nil, current: current).isEmpty)
        #expect(StateRules.finishedThreads(previous: current, current: current).isEmpty)
        let stopped = StateRules.snapshot(rows: rows, now: now, source: .t3NotRunning)
        #expect(StateRules.finishedThreads(previous: previous, current: stopped).isEmpty)
    }

    @Test func firstPollAfterResetDoesNotNotifyAboutHiddenChanges() {
        var history = PollNotificationHistory()
        let beforeHide = StateRules.snapshot(rows: [row("old-run", status: .running)], now: now, source: .ok)
        let initial = history.record(beforeHide, notifyNeedsInput: true, notifyRunsFinish: true)
        #expect(initial.needsInput.isEmpty)
        #expect(initial.finished.isEmpty)

        history.reset()
        let waiting = row("hidden-input", status: .waiting)
        let afterShow = StateRules.snapshot(rows: [row("old-run", status: .failed, completedAt: now),
                                                  row("new-run", status: .running), waiting], now: now, source: .ok)
        let resumed = history.record(afterShow, notifyNeedsInput: true, notifyRunsFinish: true)
        #expect(resumed.needsInput.isEmpty)
        #expect(resumed.finished.isEmpty)

        let updated = StateRules.snapshot(rows: [row("new-run", status: .completed, completedAt: now),
                                                row("visible-input", status: .waiting), waiting], now: now, source: .ok)
        let observed = history.record(updated, notifyNeedsInput: true, notifyRunsFinish: true)
        #expect(observed.needsInput.map(\.id) == ["visible-input"])
        #expect(observed.finished.map(\.id) == ["new-run"])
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

    @Test func unreadResultDoesNotHideActiveWorkFromThePet() {
        let ready = row("ready", status: .completed, completedAt: now - 60)
        let running = row("running", status: .running)
        let snapshot = StateRules.snapshot(rows: [ready, running], now: now, source: .ok)
        #expect(snapshot.threads.map(\.state) == [.ready, .running])
        #expect(snapshot.petState == .running)
        #expect(StateRules.snapshot(rows: [ready], now: now, source: .ok).petState == .ready)
    }

    @Test func unreadParentResultDoesNotHideActiveSubagentWorkFromThePet() {
        let ready = row("root", status: .completed, completedAt: now - 60)
        let child = row("child", status: .running, root: "root")
        let snapshot = StateRules.snapshot(rows: [ready, child], now: now, source: .ok)
        #expect(snapshot.threads.map(\.state) == [.ready])
        #expect(snapshot.petState == .running)
        #expect(StateRules.snapshot(rows: [ready, row("child", status: .running, snoozedUntil: now + 1,
                                                   root: "root")], now: now, source: .ok).petState == .ready)
    }

    @Test func sourceNotRunningIsSleeping() {
        #expect(StateRules.snapshot(rows: [row()], now: now, source: .t3NotRunning).petState == .sleeping)
    }

    @Test func sourceErrorIsBlocked() {
        #expect(StateRules.snapshot(rows: [row(pending: true)], now: now, source: .error("x")).petState == .blocked)
    }
}
