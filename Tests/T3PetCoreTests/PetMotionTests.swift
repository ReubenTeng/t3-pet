import Foundation
import Testing
@testable import T3PetCore

struct PetMotionTests {
    private struct SeededRandom: RandomNumberGenerator {
        var seed: UInt64

        mutating func next() -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return seed
        }
    }

    @Test func armsOnlyAvailableActivitiesAndHonorsDeadlines() throws {
        var random = SeededRandom(seed: 7)
        var schedule = MotionSchedule()
        schedule.arm(at: 100, hasStunts: false, hasFriends: false, using: &random)
        #expect(schedule.stuntAt == nil && schedule.visitAt == nil)
        schedule.arm(at: 100, hasStunts: true, hasFriends: true, using: &random)
        let stunt = try #require(schedule.stuntAt)
        let visit = try #require(schedule.visitAt)
        #expect((120...140).contains(stunt))
        #expect((280...400).contains(visit))
        schedule.arm(at: 110, hasStunts: true, hasFriends: true, using: &random)
        #expect(schedule.stuntAt == stunt && schedule.visitAt == visit)
        let earlyVisit = schedule.takeVisit(at: visit - 0.01)
        let dueVisit = schedule.takeVisit(at: visit)
        let repeatedVisit = schedule.takeVisit(at: visit)
        #expect(!earlyVisit && dueVisit && !repeatedVisit)
        #expect(schedule.takeStunt(at: stunt - 0.01, petID: "pet", names: ["kick"], using: &random) == nil)
        #expect(schedule.takeStunt(at: stunt, petID: "pet", names: ["kick"], using: &random) == "kick")
        schedule.disarm()
        #expect(schedule.stuntAt == nil && schedule.visitAt == nil)
    }

    @Test func doesNotRepeatStuntsWhenThereIsAnotherChoice() throws {
        var random = SeededRandom(seed: 2)
        var schedule = MotionSchedule()
        var previous: String?
        for index in 0..<12 {
            schedule.arm(at: Double(index) * 50, hasStunts: true, hasFriends: false, using: &random)
            let time = try #require(schedule.stuntAt)
            let current = try #require(schedule.takeStunt(at: time, petID: "pet", names: ["kick", "skate"], using: &random))
            #expect(current != previous)
            previous = current
            schedule.disarm()
        }
    }

    @Test func selectsOtherPetsFromBothLibrariesAndSkipsSinglePetLibraries() throws {
        let pets = PetLibrary(builtInDir: petFixtures, userDir: motionFixtures).reload().pets
        let current = try #require(pets.first { $0.manifest.kind == .sprite })
        var random = SeededRandom(seed: 4)
        #expect(MotionSchedule.friend(in: [current], excluding: current.manifest.id, using: &random) == nil)
        var ids: Set<String> = []
        for _ in 0..<30 {
            let friend = try #require(MotionSchedule.friend(in: pets, excluding: current.manifest.id, using: &random))
            ids.insert(friend.manifest.id)
        }
        #expect(ids == Set(pets.map(\.manifest.id).filter { $0 != current.manifest.id }))
        #expect(ids.contains("performer"))
    }

    @Test func motionStopsWhenTheAppIsNotEligible() {
        for state in [ThreadState.idle, .ready, .blocked, .sleeping, .needsInput] {
            let gate = MotionEligibility(state: state)
            #expect(!gate.allowsWander && !gate.allowsVisit())
            #expect(gate.allowsVisit(manual: true) == (state != .needsInput))
        }
        for gate in [MotionEligibility(state: .running, visible: false),
                     MotionEligibility(state: .running, interacting: true),
                     MotionEligibility(state: .running, fullScreen: true),
                     MotionEligibility(state: .running, sameDisplay: false)] {
            #expect(!gate.allowsWander && !gate.allowsVisit() && !gate.allowsVisit(manual: true))
        }
        let warningGate = MotionEligibility(state: .running, warning: true)
        #expect(!warningGate.allowsWander && !warningGate.allowsVisit() && warningGate.allowsVisit(manual: true))
        let noWander = MotionEligibility(state: .idle, wandering: false, visits: false)
        #expect(!noWander.allowsWander && !noWander.allowsVisit() && noWander.allowsVisit(manual: true))
        let noVisits = MotionEligibility(state: .running, visits: false)
        #expect(noVisits.allowsWander && !noVisits.allowsVisit() && noVisits.allowsVisit(manual: true))
        let transition = MotionEligibility(state: .running, runningClip: false)
        #expect(!transition.allowsWander && !transition.allowsVisit() && transition.allowsVisit(manual: true))
        #expect(MotionEligibility(state: .running).allowsVisit())
    }

    @Test func anObstructionRetriesOnlyADueOrActiveVisit() throws {
        var random = SeededRandom(seed: 7)
        var schedule = MotionSchedule()
        schedule.arm(at: 100, hasStunts: false, hasFriends: true, using: &random)
        let due = try #require(schedule.visitAt)
        schedule.retryObstructedVisit(at: due - 1, wasVisiting: false, using: &random)
        #expect(schedule.visitAt == due)
        schedule.retryObstructedVisit(at: due, wasVisiting: false, using: &random)
        let retry = try #require(schedule.visitAt)
        #expect((10...20).contains(retry - due))
        let started = schedule.takeVisit(at: retry)
        #expect(started)
        let abort = retry + 3
        schedule.retryObstructedVisit(at: abort, wasVisiting: true, using: &random)
        let next = try #require(schedule.visitAt)
        schedule.arm(at: abort, hasStunts: false, hasFriends: true, using: &random)
        #expect(schedule.visitAt == next && (10...20).contains(next - abort))
    }

    @Test func anOpenMenuDoesNotReplaceAnActiveManualVisit() {
        var gate = MotionEligibility(state: .running, trackingMenu: true)
        #expect(!gate.allowsWander && !gate.allowsVisit() && !gate.allowsVisit(manual: true))
        #expect(gate.visitBlock(manual: true, continuing: true) == nil)
        gate.interacting = true
        #expect(gate.visitBlock(manual: true, continuing: true) != nil)
        gate.interacting = false
        gate.state = .needsInput
        #expect(gate.visitBlock(manual: true, continuing: true) != nil)
    }

    @Test func usesWanderTuningButKeepsPointerRest() {
        var random = SeededRandom(seed: 5)
        let tuning = WanderTuning(speed: 120, pauseMin: 0.2, pauseMax: 0.2)
        #expect(WanderPlanner.restDuration(tuning: tuning, using: &random) == 0.2)
        #expect((2...4).contains(WanderPlanner.restDuration(pointerNearby: true, tuning: tuning, using: &random)))
        let duration = WanderPlanner.tripDuration(from: .zero, to: CGPoint(x: 120, y: 0), scale: 1, speed: tuning.speed)
        #expect(duration == 1)
    }

    @Test func stuntUsesItsClipLengthAndStopsTravelAtTheFirstWindow() throws {
        let pet = try #require(PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures).reload().pets.first)
        let (frames, spec) = try #require(pet.exactClip(named: "kick"))
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 150)
        let frame = CGRect(x: 40, y: 30, width: 30, height: 40)
        let window = CGRect(x: 100, y: 20, width: 20, height: 90)
        var plan = StuntPlan(frames: frames, spec: spec, startX: frame.minX, facing: .right)
        #expect(plan.duration == 0.5)
        let step = plan.step(at: 0.4, from: frame, in: bounds, windows: [window])
        #expect(step.origin == CGPoint(x: 70, y: 30) && !step.finished)
        let end = plan.step(at: 0.5, from: CGRect(origin: step.origin, size: frame.size), in: bounds, windows: [])
        #expect(end.origin == step.origin && end.finished)
        var left = StuntPlan(frames: frames, spec: spec, startX: frame.minX, facing: .left)
        #expect(left.step(at: 0.1, from: frame, in: bounds, windows: []).origin.x == 20)
        #expect(left.step(at: 0.5, from: frame, in: bounds, windows: []).origin.x == bounds.minX)
        let (stillFrames, stillSpec) = try #require(pet.exactClip(named: "backflip"))
        var still = StuntPlan(frames: stillFrames, spec: stillSpec, startX: frame.minX, facing: .right)
        #expect(still.step(at: 1, from: frame, in: bounds, windows: []).origin == frame.origin)
    }

    @Test func checksTheWholePathForWindows() {
        let frame = CGRect(x: 5, y: 5, width: 12, height: 12)
        let wall = CGRect(x: 50, y: 40, width: 20, height: 20)
        #expect(!MotionPath.isClear(from: frame, to: CGPoint(x: 100, y: 100), windows: [wall]))
        #expect(MotionPath.isClear(from: frame, to: CGPoint(x: 100, y: 15), windows: [wall]))
        #expect(!MotionPath.isClear(from: wall, to: wall.origin, windows: [wall]))
        let emptyRects = [CGRect(x: 20, y: 5, width: 0, height: 20), CGRect(x: 20, y: 5, width: 20, height: 0),
                          .zero, .null]
        #expect(MotionPath.isClear(from: frame, to: CGPoint(x: 100, y: 5), windows: emptyRects))
    }

    @Test func defersFailedVisitWithShortBackoffAndGuardsTripPause() throws {
        var random = SeededRandom(seed: 11)
        var schedule = MotionSchedule()
        schedule.arm(at: 100, hasStunts: false, hasFriends: true, using: &random)
        let firstVisit = try #require(schedule.visitAt)
        #expect(schedule.isVisitDue(at: firstVisit))
        let tookVisit = schedule.takeVisit(at: firstVisit)
        #expect(tookVisit)
        #expect(schedule.visitAt == nil)

        schedule.deferVisit(from: firstVisit, using: &random)
        let retryVisit = try #require(schedule.visitAt)
        #expect((firstVisit + 10 ... firstVisit + 20).contains(retryVisit))

        schedule.arm(at: firstVisit + 1, hasStunts: false, hasFriends: true, using: &random)
        #expect(schedule.visitAt == retryVisit)

        let nextTrip = firstVisit + 30
        #expect(schedule.nextDeadline(nextTrip: nextTrip, holdUntil: 0, dragPause: 0) == retryVisit)
        #expect(!MotionSchedule.canStartTrip(at: firstVisit, nextTrip: nextTrip, holdUntil: 0, dragPause: 0))
        #expect(MotionSchedule.canStartTrip(at: nextTrip, nextTrip: nextTrip, holdUntil: 0, dragPause: 0))
        #expect(!MotionSchedule.canStartTrip(at: nextTrip, nextTrip: nextTrip, holdUntil: nextTrip + 2, dragPause: 0))
        #expect(!MotionSchedule.canStartTrip(at: nextTrip, nextTrip: nextTrip, holdUntil: 0, dragPause: nextTrip + 5))
    }

    @Test func stuntHandlesNegativeTravelAndStartingInsideAWindow() throws {
        let pet = try #require(PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures).reload().pets.first)
        let (frames, _) = try #require(pet.exactClip(named: "kick"))
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 150)
        let frame = CGRect(x: 40, y: 30, width: 30, height: 40)

        let negativeSpec = ClipSpec(frames: .inline(["a", "b"]), count: 2, fps: 4, loop: false, color: nil, travel: -120)
        var negative = StuntPlan(frames: frames, spec: negativeSpec, startX: frame.minX, facing: .right)
        #expect(negative.step(at: 0.25, from: frame, in: bounds, windows: []).origin == frame.origin)
        #expect(negative.step(at: 0.5, from: frame, in: bounds, windows: []).origin == frame.origin)

        let travelSpec = ClipSpec(frames: .inline(["a", "b"]), count: 2, fps: 4, loop: false, color: nil, travel: 200)
        var overlapping = StuntPlan(frames: frames, spec: travelSpec, startX: frame.minX, facing: .right)
        let window = CGRect(x: 50, y: 20, width: 40, height: 60)
        let blocked = overlapping.step(at: 0.2, from: frame, in: bounds, windows: [window])
        #expect(blocked.origin == frame.origin && !blocked.finished)
        let afterClear = overlapping.step(at: 0.5, from: frame, in: bounds, windows: [])
        #expect(afterClear.origin == frame.origin && afterClear.finished)
    }

    @Test func horizontalAllowsMovingBackIntoBoundsAndClipsPointerToDisplay() throws {
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 150)
        let outsideLeft = CGRect(x: -0.5, y: 30, width: 30, height: 40)
        #expect(MotionPath.horizontal(from: outsideLeft, toward: 20, in: bounds, windows: []).x == 20)
        #expect(MotionPath.horizontal(from: outsideLeft, toward: -10, in: bounds, windows: []).x == -0.5)

        let outsideRight = CGRect(x: 270.5, y: 30, width: 30, height: 40)
        #expect(MotionPath.horizontal(from: outsideRight, toward: 250, in: bounds, windows: []).x == 250)
        #expect(MotionPath.horizontal(from: outsideRight, toward: 280, in: bounds, windows: []).x == 270.5)

        let outsideBottom = CGRect(x: 40, y: -0.5, width: 30, height: 40)
        #expect(MotionPath.horizontal(from: outsideBottom, toward: 80, in: bounds, windows: []) == CGPoint(x: 80, y: -0.5))

        let spec = ClipSpec(frames: .inline(["a", "b"]), count: 2, fps: 4, loop: false, color: nil, travel: 100)
        var stunt = StuntPlan(frames: .ascii(["a", "b"]), spec: spec, startX: outsideLeft.minX, facing: .right)
        let first = stunt.step(at: 0.1, from: outsideLeft, in: bounds, windows: [])
        #expect(abs(first.origin.x - 9.5) < 0.001)
        let second = stunt.step(at: 0.2, from: CGRect(origin: first.origin, size: outsideLeft.size), in: bounds, windows: [])
        #expect(abs(second.origin.x - 19.5) < 0.001)

        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let offscreenFriend = CGRect(x: 1921, y: 400, width: 64, height: 64)
        #expect(!WanderPlanner.shouldStop(for: CGPoint(x: 1950, y: 420), petRect: offscreenFriend, in: display))
        let partialFriend = CGRect(x: 1900, y: 400, width: 64, height: 64)
        #expect(!WanderPlanner.shouldStop(for: CGPoint(x: 2010, y: 420), petRect: partialFriend, in: display))
        #expect(WanderPlanner.shouldStop(for: CGPoint(x: 1880, y: 420), petRect: partialFriend, in: display))
    }
}
