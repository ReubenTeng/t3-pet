import AppKit
import Testing
@testable import T3Pet
import T3PetCore

struct PetViewMotionTests {
    @MainActor @Test func theMainPanelKeepsAppKitsFrameConstraint() {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { return }
        let main = PetPanel()
        let reference = NSPanel(contentRect: main.frame, styleMask: main.styleMask, backing: .buffered, defer: false)
        main.level = .normal
        main.collectionBehavior = reference.collectionBehavior
        let outside = main.frame.offsetBy(dx: screen.frame.minX - 48, dy: screen.frame.maxY + 48)
        #expect(main.constrainFrameRect(outside, to: screen) == reference.constrainFrameRect(outside, to: screen))
    }

    @MainActor @Test func aRealInputRequestReplacesMotionWithTheWave() throws {
        let library = PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures.appendingPathComponent("absent"))
        let pet = try #require(library.reload().pets.first)
        let view = PetView(frame: CGRect(x: 0, y: 0, width: 96, height: 84))
        view.setPet(pet)
        view.setRunning(true)
        defer { view.setRunning(false) }

        let start = ProcessInfo.processInfo.systemUptime
        let sprite = try #require(view.layer?.sublayers?.first)
        view.playMotionClip(["needs_input"], facing: .right, start: start)
        let wave = try #require(sprite.contents as AnyObject?)
        view.clearMotionClip()
        view.setState(.running, needsInputCount: 0, warning: false)
        view.playMotionClip(["kick"], facing: .left, start: start)
        let stunt = try #require(sprite.contents as AnyObject?)
        #expect(stunt !== wave)

        view.setState(.needsInput, needsInputCount: 1, warning: false)
        #expect((sprite.contents as AnyObject?) === wave)
        #expect(!view.allowsWandering)
    }

    @MainActor @Test func friendViewDoesNotScheduleIdleSleepTimer() throws {
        let library = PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures.appendingPathComponent("absent"))
        let pet = try #require(library.reload().pets.first)
        let mainView = PetView(frame: CGRect(x: 0, y: 0, width: 96, height: 84))
        let friendView = PetView(frame: CGRect(x: 0, y: 0, width: 96, height: 84), allowsIdleSleep: false)
        mainView.setPet(pet)
        friendView.setPet(pet)
        mainView.setRunning(true)
        friendView.setRunning(true)
        defer {
            mainView.setRunning(false)
            friendView.setRunning(false)
        }
        #expect(mainView.hasTransitionTimer)
        #expect(!friendView.hasTransitionTimer)
    }

    @MainActor @Test func manualVisitClipPlaysDuringLimitWarning() throws {
        let library = PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures.appendingPathComponent("absent"))
        let pet = try #require(library.reload().pets.first)
        let view = PetView(frame: CGRect(x: 0, y: 0, width: 96, height: 84))
        view.setPet(pet)
        view.setRunning(true)
        defer { view.setRunning(false) }

        let start = ProcessInfo.processInfo.systemUptime
        let sprite = try #require(view.layer?.sublayers?.first)
        view.setState(.running, needsInputCount: 0, warning: true)
        let warningFrame = try #require(sprite.contents as AnyObject?)

        view.playMotionClip(["kick"], facing: .right, start: start, overridesWarning: false)
        #expect((sprite.contents as AnyObject?) === warningFrame)

        view.playMotionClip(["kick"], facing: .right, start: start, overridesWarning: true)
        #expect((sprite.contents as AnyObject?) !== warningFrame)
    }
}
