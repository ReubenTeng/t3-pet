import T3PetCore

struct PollNotificationHistory {
    private var previousPolledSnapshot: PetSnapshot?
    private var previousNeedsInput: Set<String>?

    mutating func record(_ next: PetSnapshot, notifyNeedsInput: Bool, notifyRunsFinish: Bool)
        -> (needsInput: [ThreadSummary], finished: [ThreadSummary]) {
        let previous = previousPolledSnapshot
        previousPolledSnapshot = next
        guard next.source == .ok, next != previous else { return ([], []) }

        let waiting = next.threads.filter { $0.state == .needsInput }
        let previousWaiting = previousNeedsInput
        previousNeedsInput = Set(waiting.map(\.id))
        let newRequests: [ThreadSummary] = if notifyNeedsInput, let previousWaiting {
            waiting.filter { !previousWaiting.contains($0.id) }
        } else { [] }
        let finished = notifyRunsFinish ? StateRules.finishedThreads(previous: previous, current: next) : []
        return (newRequests, finished)
    }

    mutating func reset() {
        previousPolledSnapshot = nil
        previousNeedsInput = nil
    }
}
