import Foundation
import Testing
@testable import T3PetCore

struct FriendSceneTests {
    private let display = CGRect(x: -900, y: 0, width: 900, height: 600)
    private let main = CGRect(x: -875, y: 240, width: 40, height: 50)
    private let friendSize = CGSize(width: 72, height: 90)
    private let distantPointer = CGPoint(x: 500, y: 500)

    private func plan(_ scene: FriendScene) throws -> FriendScene.Plan {
        try #require(scene.plan(main: main, friendSize: friendSize, display: display, visible: display,
                                pointer: distantPointer, windows: [], mainInset: 4, friendInset: 10))
    }

    @Test func usesTheClosestEdgeAndAlignsDifferentPets() throws {
        let plan = try plan(.dance)
        let entry = plan.moment(at: 0)
        let stage = plan.moment(at: plan.entryDuration + 0.1)
        let done = plan.moment(at: plan.duration)
        #expect(entry.main.origin == main.origin && entry.friend.cue == .walk)
        #expect(entry.friend.origin.x + friendSize.width < display.minX)
        #expect(stage.main.origin.y + 4 == stage.friend.origin.y + 10)
        #expect(stage.friend.origin.x + friendSize.width < stage.main.origin.x)
        #expect(done.friend.origin == entry.friend.origin && done.friend.cue == .walk)
    }

    @Test func chaseCompletesOneLapThenReversesTheLead() throws {
        let plan = try plan(.chase)
        let start = plan.moment(at: plan.entryDuration)
        let moving = plan.moment(at: plan.entryDuration + 0.4)
        let turn = plan.moment(at: plan.entryDuration + 3)
        let reverse = plan.moment(at: plan.entryDuration + 3.4)
        let cheer = plan.moment(at: plan.entryDuration + 6.1)
        #expect(moving.main.cue == .walk && moving.friend.cue == .walk)
        #expect(moving.main.origin.x < start.main.origin.x)
        #expect(moving.friend.origin.y > start.friend.origin.y)
        #expect(turn.main.origin == start.main.origin && turn.friend.origin == start.friend.origin)
        #expect(reverse.main.origin.y > turn.main.origin.y)
        #expect(reverse.friend.origin.x > turn.friend.origin.x)
        #expect(cheer.main.cue == .ready && cheer.friend.cue == .ready && cheer.effect == .hearts)
    }

    @Test func fightUsesDustForTwoSecondsThenShowsBlockedClips() throws {
        let plan = try plan(.fight)
        func moment(_ time: Double) -> FriendScene.Moment { plan.moment(at: plan.entryDuration + time) }
        #expect(moment(1).main.cue == .walk)
        #expect(moment(1.8).main.cue == .fight && moment(1.8).friend.cue == .fight)
        #expect(moment(1.8).main.cue.clips == ["fight", "walk", "idle"])
        #expect(moment(2.26).effect == .dust && moment(2.26).hidesPets)
        #expect(moment(4.24).effect == .dust && moment(4.24).hidesPets)
        #expect(moment(4.26).effect == nil && !moment(4.26).hidesPets)
        #expect(moment(4.26).main.cue == .blocked && moment(4.26).friend.cue == .blocked)
    }

    @Test func danceAlternatesAndThenBothPetsCheer() throws {
        let plan = try plan(.dance)
        let first = plan.moment(at: plan.entryDuration + 1)
        let second = plan.moment(at: plan.entryDuration + 3)
        let end = plan.moment(at: plan.entryDuration + 7)
        #expect(first.main.cue == .dance && first.friend.cue == .idle)
        #expect(second.main.cue == .idle && second.friend.cue == .dance)
        #expect(first.main.facing != first.friend.facing)
        #expect(first.main.cue.clips == ["dance", "ready", "idle"])
        #expect(end.main.cue == .ready && end.friend.cue == .ready)
    }

    @Test func highFiveApproachesWavesAndShowsASpark() throws {
        let plan = try plan(.highFive)
        let approach = plan.moment(at: plan.entryDuration + 0.1)
        let wave = plan.moment(at: plan.entryDuration + 2)
        let spark = plan.moment(at: plan.entryDuration + 3.5)
        let cheer = plan.moment(at: plan.entryDuration + 5)
        #expect(approach.main.cue == .walk && approach.friend.cue == .walk)
        #expect(approach.main.cue.clips == ["walk", "idle"])
        #expect(abs(wave.main.origin.x - wave.friend.origin.x) < abs(approach.main.origin.x - approach.friend.origin.x))
        #expect(wave.main.cue == .wave && wave.friend.cue == .wave && wave.effect == nil)
        #expect(wave.main.cue.clips.first == "needs_input")
        #expect(spark.effect == .spark)
        #expect(cheer.main.cue == .ready && cheer.friend.cue == .ready)
    }

    @Test func visitsSkipBlockedOrPointerOccupiedSpace() {
        for scene in FriendScene.allCases {
            #expect(scene.plan(main: main, friendSize: friendSize, display: display, visible: display,
                               pointer: distantPointer, windows: [display]) == nil)
            #expect(scene.plan(main: main, friendSize: friendSize, display: display, visible: display,
                               pointer: main.origin, windows: []) == nil)
        }
    }

    @Test func everySceneKeepsBothPetsOnScreenUntilDeparture() throws {
        for scene in FriendScene.allCases {
            let plan = try plan(scene)
            #expect((6...10).contains(plan.sceneDuration))
            for index in 1..<80 {
                let moment = plan.moment(at: plan.entryDuration + Double(index) / 10)
                #expect(display.contains(CGRect(origin: moment.main.origin, size: main.size)))
                #expect(display.contains(CGRect(origin: moment.friend.origin, size: friendSize)))
            }
        }
    }
}
