import Foundation
import Testing
@testable import T3PetCore

struct FriendSceneTests {
    private struct SeededRandom: RandomNumberGenerator {
        var seed: UInt64

        mutating func next() -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return seed
        }
    }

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

    @Test func twoDisplayLayoutClipsFriendPanelAndIgnoresAdjacentDisplayPointer() throws {
        let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let adjacent = CGRect(x: 1920, y: -249, width: 1920, height: 1243)
        let mainRect = CGRect(x: 1840, y: 400, width: 48, height: 48)
        let visitorSize = CGSize(width: 64, height: 64)
        let adjacentPointer = CGPoint(x: 2010, y: 420)

        let plan = try #require(FriendScene.dance.plan(main: mainRect, friendSize: visitorSize, display: primary,
                                                       visible: primary, pointer: adjacentPointer, windows: []))
        let start = plan.moment(at: 0)
        #expect(start.friend.origin.x >= primary.maxX)
        #expect(Placement.clipped(frame: CGRect(origin: start.friend.origin, size: visitorSize), in: primary) == nil)

        var sawPartialEntry = false
        for step in 0...100 {
            let elapsed = plan.duration * Double(step) / 100
            let moment = plan.moment(at: elapsed)
            let friendFrame = CGRect(origin: moment.friend.origin, size: visitorSize)
            if let clipped = Placement.clipped(frame: friendFrame, in: primary) {
                #expect(primary.contains(clipped.panel))
                #expect(clipped.panel.intersection(adjacent).isEmpty)
                #expect(abs((clipped.panel.minX + clipped.content.minX) - friendFrame.minX) < 0.001)
                #expect(abs((clipped.panel.minY + clipped.content.minY) - friendFrame.minY) < 0.001)
                #expect(clipped.content.size == visitorSize)
                if friendFrame.maxX > primary.maxX && friendFrame.minX > primary.maxX - visitorSize.width / 2 {
                    sawPartialEntry = true
                }
            }
        }
        #expect(sawPartialEntry)
    }

    @Test func respectsMenuBarAndDockInsetsWhenVisibleDiffersFromDisplay() throws {
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visible = CGRect(x: 0, y: 70, width: 1920, height: 985)
        let insetVisible = visible.insetBy(dx: 8, dy: 8)
        let visitorSize = CGSize(width: 64, height: 64)
        let farPointer = CGPoint(x: 1800, y: 500)

        for mainY in [CGFloat(72), CGFloat(995)] {
            let mainRect = CGRect(x: 900, y: mainY, width: 48, height: 48)
            let plan = try #require(FriendScene.dance.plan(main: mainRect, friendSize: visitorSize, display: full,
                                                           visible: visible, pointer: farPointer, windows: []))
            let entry = plan.moment(at: 0)
            let entryFrame = CGRect(origin: entry.friend.origin, size: visitorSize)
            #expect(entryFrame.intersection(full).isEmpty)

            let stage = plan.moment(at: plan.entryDuration + 0.1)
            #expect(insetVisible.contains(CGRect(origin: stage.main.origin, size: mainRect.size)))
            #expect(insetVisible.contains(CGRect(origin: stage.friend.origin, size: visitorSize)))
        }
    }

    @Test func entersFromRightTopAndBottomEdgesWhenClosest() throws {
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visitorSize = CGSize(width: 64, height: 64)
        let farPointer = CGPoint(x: 960, y: 540)

        let rightPlan = try #require(FriendScene.dance.plan(main: CGRect(x: 1840, y: 500, width: 48, height: 48),
                                                            friendSize: visitorSize, display: full, visible: full,
                                                            pointer: farPointer, windows: []))
        #expect(rightPlan.moment(at: 0).friend.origin.x >= full.maxX)

        let bottomPlan = try #require(FriendScene.dance.plan(main: CGRect(x: 940, y: 40, width: 48, height: 48),
                                                             friendSize: visitorSize, display: full, visible: full,
                                                             pointer: farPointer, windows: []))
        #expect(bottomPlan.moment(at: 0).friend.origin.y + visitorSize.height <= full.minY)

        let topPlan = try #require(FriendScene.dance.plan(main: CGRect(x: 940, y: 1000, width: 48, height: 48),
                                                          friendSize: visitorSize, display: full, visible: full,
                                                          pointer: farPointer, windows: []))
        #expect(topPlan.moment(at: 0).friend.origin.y >= full.maxY)
    }

    @Test func fallsBackToAnotherEdgeWhenNearestEdgeIsBlocked() throws {
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let mainRect = CGRect(x: 160, y: 500, width: 48, height: 48)
        let visitorSize = CGSize(width: 64, height: 64)
        let leftWall = CGRect(x: 0, y: 0, width: 30, height: 1080)
        let plan = try #require(FriendScene.dance.plan(main: mainRect, friendSize: visitorSize, display: full,
                                                       visible: full, pointer: CGPoint(x: 1800, y: 500),
                                                       windows: [leftWall]))
        let entry = plan.moment(at: 0).friend.origin
        #expect(entry.x + visitorSize.width > full.minX)
    }

    @Test func sceneChoiceFallsBackAcrossScenesOnlyForSurpriseMe() throws {
        let shortDisplay = CGRect(x: 0, y: 0, width: 900, height: 150)
        let mainRect = CGRect(x: 400, y: 30, width: 40, height: 50)
        let visitorSize = CGSize(width: 72, height: 90)
        let farPointer = CGPoint(x: 0, y: 0)

        var seedForChaseFirst: UInt64 = 1
        while true {
            var probe = SeededRandom(seed: seedForChaseFirst)
            if FriendScene.candidateScenes(preferred: nil, using: &probe).first == .chase { break }
            seedForChaseFirst += 1
        }

        var specificRandom = SeededRandom(seed: seedForChaseFirst)
        #expect(FriendScene.plan(preferred: .chase, main: mainRect, friendSize: visitorSize, display: shortDisplay,
                                 visible: shortDisplay, pointer: farPointer, windows: [],
                                 using: &specificRandom) == nil)

        var surpriseRandom = SeededRandom(seed: seedForChaseFirst)
        let fallback = try #require(FriendScene.plan(preferred: nil, main: mainRect, friendSize: visitorSize,
                                                     display: shortDisplay, visible: shortDisplay,
                                                     pointer: farPointer, windows: [], using: &surpriseRandom))
        #expect(fallback.scene != .chase)

        var blockedRandom = SeededRandom(seed: seedForChaseFirst)
        #expect(FriendScene.plan(preferred: nil, main: mainRect, friendSize: visitorSize, display: shortDisplay,
                                 visible: shortDisplay, pointer: farPointer, windows: [shortDisplay],
                                 using: &blockedRandom) == nil)

        let tallDisplay = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let leftWall = CGRect(x: 0, y: 0, width: 30, height: 1080)
        var chaseRandom = SeededRandom(seed: seedForChaseFirst)
        let chaseFallbackEdge = try #require(FriendScene.plan(preferred: .chase,
                                                              main: CGRect(x: 160, y: 400, width: 48, height: 48),
                                                              friendSize: CGSize(width: 64, height: 64),
                                                              display: tallDisplay, visible: tallDisplay,
                                                              pointer: CGPoint(x: 1800, y: 500),
                                                              windows: [leftWall], using: &chaseRandom))
        #expect(chaseFallbackEdge.scene == .chase)
        #expect(chaseFallbackEdge.moment(at: 0).friend.origin.x + 64 > tallDisplay.minX)
    }

    @Test func manualCallAllowsOverlapWithMaximizedFrontWindowAndNearbyPointer() throws {
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let maximizedWindow = visible
        let speedyRect = CGRect(x: 1740, y: 800, width: 112, height: 112)
        let friendSize = CGSize(width: 112, height: 112)
        let pointerOnPet = CGPoint(x: speedyRect.midX, y: speedyRect.midY)

        for scene in FriendScene.allCases {
            var automaticRandom = SeededRandom(seed: 3)
            #expect(FriendScene.plan(preferred: scene, main: speedyRect, friendSize: friendSize, display: full,
                                     visible: visible, pointer: pointerOnPet, windows: [maximizedWindow],
                                     allowOverlap: false, using: &automaticRandom) == nil)

            var manualRandom = SeededRandom(seed: 3)
            let plan = try #require(FriendScene.plan(preferred: scene, main: speedyRect, friendSize: friendSize,
                                                     display: full, visible: visible, pointer: pointerOnPet,
                                                     windows: [maximizedWindow], allowOverlap: true,
                                                     using: &manualRandom))
            #expect(plan.scene == scene)
            let entry = plan.moment(at: 0)
            #expect(CGRect(origin: entry.friend.origin, size: friendSize).intersection(full).isEmpty)
            let mid = plan.moment(at: plan.entryDuration + 0.5)
            #expect(visible.contains(CGRect(origin: mid.main.origin, size: speedyRect.size)))
            #expect(visible.contains(CGRect(origin: mid.friend.origin, size: friendSize)))
        }

        var randomChoice = SeededRandom(seed: 9)
        let surprise = try #require(FriendScene.plan(preferred: nil, main: speedyRect, friendSize: friendSize,
                                                     display: full, visible: visible, pointer: pointerOnPet,
                                                     windows: [maximizedWindow], allowOverlap: true,
                                                     using: &randomChoice))
        #expect(FriendScene.allCases.contains(surprise.scene))
    }

    @Test func manualCallPrefersWindowClearEdgeWhenOnlyPointerIsNear() throws {
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let mainRect = CGRect(x: 160, y: 500, width: 64, height: 64)
        let visitorSize = CGSize(width: 64, height: 64)
        let leftWall = CGRect(x: 0, y: 0, width: 30, height: 1080)
        let pointerOnPet = CGPoint(x: mainRect.midX, y: mainRect.midY)

        var random = SeededRandom(seed: 5)
        let plan = try #require(FriendScene.plan(preferred: .dance, main: mainRect, friendSize: visitorSize,
                                                 display: full, visible: full, pointer: pointerOnPet,
                                                 windows: [leftWall], allowOverlap: true, using: &random))
        let entry = plan.moment(at: 0).friend.origin
        #expect(entry.x + visitorSize.width > full.minX)
    }

    @Test func parsesDebugSceneNames() {
        #expect(FriendScene.parse("chase") == .chase)
        #expect(FriendScene.parse("Fight") == .fight)
        #expect(FriendScene.parse("dance") == .dance)
        #expect(FriendScene.parse("dance-off") == .dance)
        #expect(FriendScene.parse("highFive") == .highFive)
        #expect(FriendScene.parse("high-five") == .highFive)
        #expect(FriendScene.parse("unknown") == nil)
    }
}
