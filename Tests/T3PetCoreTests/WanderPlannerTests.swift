import Foundation
import Testing
@testable import T3PetCore

struct WanderPlannerTests {
    private struct SeededRandom: RandomNumberGenerator {
        var seed: UInt64

        mutating func next() -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return seed
        }
    }

    private let screen = CGRect(x: -2000, y: 120, width: 1600, height: 900)
    private let size = CGSize(width: 96, height: 84)
    private let origin = CGPoint(x: -1232, y: 568)
    private let distantPointer = CGPoint(x: 900, y: 600)

    @Test func targetsStayInsideVisibleFrameAndAwayFromPointer() throws {
        let pointer = CGPoint(x: -1010, y: 600)
        var random = SeededRandom(seed: 15)
        for _ in 0..<100 {
            let target = try #require(WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size,
                                                               pointer: pointer, frontWindows: [], using: &random))
            let rect = CGRect(origin: target, size: size)
            #expect(screen.insetBy(dx: 8, dy: 8).contains(rect))
            let closest = CGPoint(x: min(rect.maxX, max(rect.minX, pointer.x)),
                                  y: min(rect.maxY, max(rect.minY, pointer.y)))
            #expect(hypot(pointer.x - closest.x, pointer.y - closest.y) > 120)
            #expect(hypot(target.x - origin.x, target.y - origin.y) <= 0.6 * screen.width)
        }
    }

    @Test func noTargetWhenThePointerCoversEveryCandidate() {
        var random = SeededRandom(seed: 4)
        let smallScreen = CGRect(x: 0, y: 0, width: 240, height: 160)
        #expect(WanderPlanner.nextTarget(from: CGPoint(x: 8, y: 8), screen: smallScreen, petSize: size,
                                         pointer: CGPoint(x: 120, y: 80), frontWindows: [], using: &random) == nil)
    }

    @Test func noTargetWhenTheScreenCannotFitThePetAndMargins() {
        var random = SeededRandom(seed: 4)
        for width in [size.width - 1, size.width + 15] {
            let smallScreen = CGRect(x: 0, y: 0, width: width, height: size.height + 16)
            #expect(WanderPlanner.nextTarget(from: CGPoint(x: 8, y: 8), screen: smallScreen, petSize: size,
                                             pointer: distantPointer, frontWindows: [], using: &random) == nil)
        }
    }

    @Test func targetRespectsScaledMinimumDistance() throws {
        var random = SeededRandom(seed: 15)
        for _ in 0..<24 {
            let target = try #require(WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size,
                                                               pointer: distantPointer, frontWindows: [], scale: 2, using: &random))
            #expect(hypot(target.x - origin.x, target.y - origin.y) >= 160)
        }
        let tightScreen = CGRect(x: 0, y: 0, width: size.width + 20, height: size.height + 20)
        #expect(WanderPlanner.nextTarget(from: CGPoint(x: 8, y: 8), screen: tightScreen, petSize: size,
                                         pointer: distantPointer, frontWindows: [], using: &random) == nil)
    }

    @Test func freeSpaceWinsOverTheFirstCoveredTarget() throws {
        var random = SeededRandom(seed: 7)
        let first = try #require(WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size,
                                                          pointer: distantPointer, frontWindows: [], using: &random))
        let window = CGRect(origin: first, size: size)
        random = SeededRandom(seed: 7)
        let target = try #require(WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size,
                                                           pointer: distantPointer, frontWindows: [window], using: &random))
        #expect(!CGRect(origin: target, size: size).intersects(window))
    }

    @Test func leastOverlapWinsWhenAllTwentyFourTargetsAreCovered() throws {
        let screen = CGRect(x: -3000, y: -3000, width: 6000, height: 6000)
        var random = SeededRandom(seed: 7)
        let candidates = try (0..<24).map { _ in
            try #require(WanderPlanner.nextTarget(from: .zero, screen: screen, petSize: size,
                                                  pointer: CGPoint(x: 5000, y: 5000), frontWindows: [], using: &random))
        }
        let expected = try #require(candidates.max(by: { $0.y < $1.y }))
        let window = CGRect(x: screen.minX, y: screen.minY, width: screen.width,
                            height: expected.y - screen.minY + 1)
        #expect(expected != candidates.first)
        random = SeededRandom(seed: 7)
        #expect(WanderPlanner.nextTarget(from: .zero, screen: screen, petSize: size,
                                         pointer: CGPoint(x: 5000, y: 5000), frontWindows: [window], using: &random) == expected)
        random = SeededRandom(seed: 7)
        #expect(WanderPlanner.nextTarget(from: .zero, screen: screen, petSize: size,
                                         pointer: CGPoint(x: 5000, y: 5000), frontWindows: [screen, window],
                                         using: &random) == candidates.first)
    }

    @Test func unionAreaCountsPartialAndTripleOverlapOnce() {
        let windows = [CGRect(x: 0, y: 0, width: 6, height: 5),
                       CGRect(x: 4, y: 2, width: 6, height: 5),
                       CGRect(x: 2, y: 3, width: 5, height: 5)]
        #expect(WanderPlanner.unionArea(windows) == 63)
    }

    @Test func onlyRunningCanWander() {
        for state in [ThreadState.idle, .ready, .needsInput, .blocked, .sleeping] {
            for clip in PetClipKey.allCases {
                #expect(!WanderPlanner.canWander(state: state, displaying: clip, warning: false))
            }
        }
    }

    @Test func runningCanWanderAfterTheEnterClip() {
        #expect(WanderPlanner.canWander(state: .running, displaying: .running, warning: false))
        #expect(!WanderPlanner.canWander(state: .running, displaying: .enter, warning: false))
    }

    @Test func warningBlocksWanderingEvenWhenShowingAnEligibleClip() {
        #expect(!WanderPlanner.canWander(state: .running, displaying: .running, warning: true))
    }

    @Test func facingFollowsHorizontalDirectionAndPointerStopsAtEightyPoints() {
        #expect(WanderPlanner.facing(from: .zero, toward: CGPoint(x: -1, y: 0), keeping: .right) == .left)
        #expect(WanderPlanner.facing(from: .zero, toward: CGPoint(x: 1, y: 0), keeping: .left) == .right)
        #expect(WanderPlanner.facing(from: .zero, toward: CGPoint(x: 0, y: 1), keeping: .left) == .left)
        let rect = CGRect(origin: .zero, size: size)
        #expect(WanderPlanner.shouldStop(for: CGPoint(x: rect.maxX + 80, y: rect.midY), petRect: rect))
        #expect(!WanderPlanner.shouldStop(for: CGPoint(x: rect.maxX + 81, y: rect.midY), petRect: rect))
        #expect(!WanderPlanner.shouldStop(for: CGPoint(x: -70, y: -70), petRect: rect))
    }

    @Test func speedScalesWithSizeAndPositionEasesAtBothEnds() {
        let target = CGPoint(x: 160, y: -120)
        #expect(WanderPlanner.tripDuration(from: .zero, to: target, scale: 1) == 5)
        #expect(WanderPlanner.tripDuration(from: .zero, to: target, scale: 2) == 2.5)
        #expect(WanderPlanner.position(from: .zero, to: target, progress: -1) == .zero)
        #expect(WanderPlanner.position(from: .zero, to: target, progress: 0.5) == CGPoint(x: 80, y: -60))
        #expect(WanderPlanner.position(from: .zero, to: target, progress: 2) == target)
        #expect(WanderPlanner.position(from: .zero, to: target, progress: 0.05).x < 8)
        #expect(WanderPlanner.position(from: .zero, to: target, progress: 0.95).x > 152)
    }

    @Test func seededTargetsAndRestTimesRepeat() {
        var first = SeededRandom(seed: 96)
        var second = first
        for _ in 0..<30 {
            let target = WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size, pointer: distantPointer,
                                                  frontWindows: [], using: &first)
            #expect(target == WanderPlanner.nextTarget(from: origin, screen: screen, petSize: size, pointer: distantPointer,
                                                       frontWindows: [], using: &second))
            let rest = WanderPlanner.restDuration(using: &first)
            #expect(rest == WanderPlanner.restDuration(using: &second))
            #expect((0.5...2).contains(rest))
            let pointerRest = WanderPlanner.restDuration(pointerNearby: true, using: &first)
            #expect(pointerRest == WanderPlanner.restDuration(pointerNearby: true, using: &second))
            #expect((2...4).contains(pointerRest))
        }
    }

    @Test func firstWalkWaitsOneSecondAndDropPausesTwoMinutes() {
        #expect(WanderPlanner.firstDelay == 1)
        #expect(WanderPlanner.dropDelay == 120)
    }

    @Test func fullScreenCheckUsesTheWholeScreenAndFlipUsesPrimaryHeight() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let quartz = CGRect(x: -1280, y: -124, width: 1280, height: 1024)
        let secondary = CGRect(x: -1280, y: 0, width: 1280, height: 1024)
        #expect(WanderPlanner.appKitRect(from: quartz, primaryHeight: primary.height) == secondary)
        #expect(WanderPlanner.appKitRect(from: CGRect(x: 20, y: 930, width: 80, height: 40), primaryHeight: 900)
                == CGRect(x: 20, y: -70, width: 80, height: 40))
        let aboveLeft = CGRect(x: -1280, y: -1024, width: 1280, height: 1024)
        #expect(WanderPlanner.appKitRect(from: aboveLeft, primaryHeight: primary.height)
                == CGRect(x: -1280, y: 900, width: 1280, height: 1024))
        #expect(WanderPlanner.isFullScreen(frontWindows: [secondary], screens: [primary, secondary]))
        #expect(!WanderPlanner.isFullScreen(frontWindows: [primary.insetBy(dx: 0, dy: 24)], screens: [primary, secondary]))
    }

    @Test func largePetWalksOverAWindowThatFillsTheVisibleScreen() throws {
        let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let second = CGRect(x: 1920, y: -249, width: 1920, height: 1205)
        let window = WanderPlanner.appKitRect(from: CGRect(x: 0, y: 30, width: 1920, height: 1050),
                                              primaryHeight: primary.height)
        let origin = CGPoint(x: 0, y: 546)
        let size = CGSize(width: 112, height: 112)
        var random = SeededRandom(seed: 7)
        #expect(!WanderPlanner.isFullScreen(frontWindows: [window], screens: [primary, second]))
        let target = try #require(WanderPlanner.nextTarget(from: origin, screen: visible, petSize: size,
                                                           pointer: CGPoint(x: 1097, y: 558), frontWindows: [window],
                                                           using: &random))
        #expect(target != origin)
        #expect(window.contains(CGRect(origin: target, size: size)))
    }

    @Test func fullScreenCheckAllowsTheNotchAndTwoPointTolerance() {
        let screen = CGRect(x: -1600, y: 100, width: 1600, height: 1000)
        let safeScreen = CGRect(x: -1600, y: 100, width: 1600, height: 968)
        let window = safeScreen.insetBy(dx: 2, dy: 2)
        #expect(!WanderPlanner.isFullScreen(frontWindows: [window], screens: [screen]))
        #expect(WanderPlanner.isFullScreen(frontWindows: [window], screens: [safeScreen]))
        #expect(!WanderPlanner.isFullScreen(frontWindows: [safeScreen.insetBy(dx: 3, dy: 2)], screens: [safeScreen]))
    }

    @Test func notchedDisplayMaximizedWindowBelowMenuBarIsNotFullScreen() {
        let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let builtInSafe = CGRect(x: 1920, y: -249, width: 1920, height: 1205.5)
        let primaryMenuBar = CGRect(x: 0, y: 1050, width: 1920, height: 30)
        let builtInMenuBar = CGRect(x: 1920, y: 956, width: 1920, height: 38)
        let maximizedBuiltIn = CGRect(x: 1920, y: -249, width: 1920, height: 1205)

        #expect(!WanderPlanner.isFullScreen(frontWindows: [maximizedBuiltIn], screens: [builtInSafe],
                                            menuBars: [primaryMenuBar, builtInMenuBar]))
        #expect(WanderPlanner.isFullScreen(frontWindows: [maximizedBuiltIn], screens: [builtInSafe],
                                           menuBars: [primaryMenuBar]))
        #expect(WanderPlanner.isFullScreen(frontWindows: [primary], screens: [primary],
                                           menuBars: [primaryMenuBar, builtInMenuBar]))
    }

    @Test func fullScreenUsesTheTopWindowOnThePetsDisplay() {
        let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let builtIn = CGRect(x: 1920, y: -249, width: 1920, height: 1243)
        let builtInSafe = CGRect(x: 1920, y: -249, width: 1920, height: 1205.5)
        let primaryMaximized = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let builtInMaximized = CGRect(x: 1920, y: -249, width: 1920, height: 1205)
        let builtInBar = CGRect(x: 1920, y: 956, width: 1920, height: 38)

        #expect(WanderPlanner.topWindowIsFullScreen(windows: [primaryMaximized, builtIn], screen: builtInSafe,
                                                    menuBars: [builtInBar]))
        #expect(!WanderPlanner.topWindowIsFullScreen(windows: [primaryMaximized, builtIn], screen: primary,
                                                     menuBars: [builtInBar]))
        #expect(!WanderPlanner.topWindowIsFullScreen(windows: [primaryMaximized, builtInMaximized, builtIn],
                                                     screen: builtInSafe, menuBars: [builtInBar]))
        #expect(WanderPlanner.topWindowIsFullScreen(windows: [builtInMaximized, primary], screen: primary,
                                                    menuBars: [builtInBar]))
    }
}
