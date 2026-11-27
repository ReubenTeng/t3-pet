import AppKit
import os
import T3PetCore

@MainActor
final class Wanderer {
    private struct Trip {
        let origin, target: CGPoint
        let start, duration: TimeInterval
    }

    private struct Stunt {
        let start: TimeInterval
        var plan: StuntPlan
    }

    private struct Visit {
        let plan: FriendScene.Plan
        let panels: FriendPanels
        let start: TimeInterval
        let display: CGRect
        let manual: Bool
    }

    private enum Activity {
        case trip(Trip), stunt(Stunt), visit(Visit)
    }

    private unowned let panel: PetPanel
    var pets: [Pet] = []
    var effectsURL: URL?
    private lazy var effects = FriendPanels.loadEffects(from: effectsURL)
    private var random = SystemRandomNumberGenerator()
    private var motionSchedule = MotionSchedule()
    private var timer: Timer?
    private var wakeAt: TimeInterval?
    private var activity: Activity?
    private var nextTrip: TimeInterval = 0
    private var holdUntil: TimeInterval = 0
    private var dragPause: TimeInterval = 0
    private var nextWindowCheck: TimeInterval = 0
    private var windows: [CGRect] = []
    private var fullScreen = false
    private let retryDelay: TimeInterval = 5
    private var lastOriginSave: TimeInterval = -.infinity
    private var originNeedsSave = false
    private var facing = WanderPlanner.Facing.right
    private let debugLogging = UserDefaults.standard.bool(forKey: "wanderDebug")
    private let log = Logger(subsystem: "dev.t3pet.T3Pet", category: "wander")
    private let friendLog = Logger(subsystem: "dev.t3pet.T3Pet", category: "friend")
    private var friendLogging: Bool {
        debugLogging
            || UserDefaults.standard.bool(forKey: "friendDebug")
            || ProcessInfo.processInfo.environment["T3PET_FRIEND_DEBUG"] == "1"
    }
    private var lastScheduleBlock: String?
    private var lastStuntBlock: String?
    private var lastVisitBlock: String?

    init(panel: PetPanel) { self.panel = panel }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var isVisitActive: Bool {
        if case .visit = activity { return true }
        return false
    }
    private var tuning: WanderTuning { panel.petView.pet?.manifest.wander ?? WanderTuning() }
    private var eligibility: MotionEligibility {
        MotionEligibility(state: panel.petView.state, wandering: Settings.wander, visits: Settings.friendVisits,
                          visible: panel.isVisible, interacting: panel.isInteracting, warning: panel.petView.hasWarning,
                          fullScreen: fullScreen, runningClip: panel.petView.allowsWandering, trackingMenu: panel.trackingMenu)
    }

    func prepareToRun() {
        fullScreen = false
        nextTrip = now + WanderPlanner.firstDelay
    }

    func dropped() {
        dragPause = now + WanderPlanner.dropDelay
        update()
    }

    func update() {
        let eligibility = eligibility
        if case let .visit(visit) = activity {
            guard let reason = visitBlock(visit) else { return }
            logSkip("Friend visit", reason)
            logFriendDebug("visit aborted in update: \(reason)")
            clearActivity()
            nextTrip = now + WanderPlanner.firstDelay
        }
        guard eligibility.allowsWander, let pet = panel.petView.pet else {
            logScheduleBlock(eligibility.wanderBlock ?? "no pet is loaded")
            stop()
            if !eligibility.wandering {
                facing = .right
                panel.petView.setWalking(false, facing: facing)
            }
            return
        }
        let time = now
        let hasStunts = !pet.stuntNames.isEmpty
        let hasFriends = eligibility.visits && hasFriend(excluding: pet)
        if debugLogging {
            logScheduleBlock(time < dragPause ? "waiting after a drop" : time < holdUntil ? "pointer pause" : nil)
            let stuntBlock = hasStunts ? nil : "no stunt clips are available"
            let visitBlock = hasFriends ? nil : (eligibility.visits ? "no other pet is available" : "Friend Visits is off")
            if let stuntBlock, stuntBlock != lastStuntBlock { logSkip("Stunt", stuntBlock) }
            if let visitBlock, visitBlock != lastVisitBlock { logSkip("Friend visit", visitBlock) }
            lastStuntBlock = stuntBlock
            lastVisitBlock = visitBlock
        }
        motionSchedule.arm(at: max(time, dragPause), hasStunts: hasStunts, hasFriends: hasFriends, using: &random)
        guard activity == nil else { return }
        let deadline = motionSchedule.nextDeadline(nextTrip: nextTrip, holdUntil: holdUntil, dragPause: dragPause)
        if deadline != wakeAt { schedule(at: deadline) }
    }

    func stop() {
        clearActivity()
        motionSchedule.disarm()
    }

    func resetEnvironment() {
        stop()
        fullScreen = false
    }

    func saveWalkOrigin() {
        if originNeedsSave { saveOrigin() }
    }

    func saveOrigin() {
        Settings.origin = panel.frame.origin
        lastOriginSave = now
        originNeedsSave = false
    }

    func checkFrontWindow() {
        guard activity != nil || timer != nil || fullScreen else { return }
        readWindows(at: now)
        update()
    }

    func updateMotion() {
        if case let .visit(visit) = activity { visit.panels.updateMotion() }
        update()
    }

    func callFriend(scene: FriendScene? = nil) {
        let requested = scene.map { String(describing: $0) } ?? "random"
        if case .visit = activity {
            logSkip("Friend visit", "visit is already playing")
            logFriendDebug("callFriend(\(requested)) refused: visit is already playing")
            return
        }
        guard let pet = panel.petView.pet else {
            logSkip("Friend visit", "no pet is loaded")
            logFriendDebug("callFriend(\(requested)) refused: no pet is loaded")
            return
        }
        var currentEligibility = eligibility
        currentEligibility.fullScreen = false
        if let reason = currentEligibility.visitBlock(manual: true) {
            logSkip("Friend visit", reason)
            logFriendDebug("callFriend(\(requested)) refused by eligibility: \(reason)")
            return
        }
        guard let screen = panel.screen, hasFriend(excluding: pet) else { return }
        let desktop = desktopWindows()
        guard !isFullScreen(on: screen, desktop: desktop) else {
            logFriendDebug("callFriend(\(requested)) refused: front window is full screen")
            return
        }
        _ = startVisit(for: pet, scene: scene, manual: true, windows: desktop.front)
    }

    private func logFriendDebug(_ message: @autoclosure () -> String) {
        guard friendLogging else { return }
        let text = message()
        friendLog.notice("\(text, privacy: .public)")
    }

    private func logSkip(_ action: String, _ reason: String) {
        guard debugLogging else { return }
        log.info("\(action, privacy: .public) skipped: \(reason, privacy: .public)")
    }

    private func logScheduleBlock(_ reason: String?) {
        guard debugLogging, reason != lastScheduleBlock else { return }
        lastScheduleBlock = reason
        if let reason { logSkip("Trip, stunt and automatic friend visit", reason) }
    }

    private func hasFriend(excluding pet: Pet) -> Bool {
        pets.contains { $0.manifest.id != pet.manifest.id }
    }

    private func wake() {
        if let reason = eligibility.wanderBlock { logScheduleBlock(reason); return }
        guard let pet = panel.petView.pet else { logScheduleBlock("no pet is loaded"); return }
        let time = now
        readWindows(at: time)
        if let reason = eligibility.wanderBlock { logScheduleBlock(reason); stop(); return }
        let frame = panel.frame
        let pointer = NSEvent.mouseLocation
        guard !WanderPlanner.shouldStop(for: pointer, petRect: frame) else {
            pauseNearPointer(at: time)
            return
        }
        if time >= max(holdUntil, dragPause), startDueActivity(for: pet, at: time) { return }
        guard MotionSchedule.canStartTrip(at: time, nextTrip: nextTrip, holdUntil: holdUntil, dragPause: dragPause) else {
            update()
            return
        }
        let scale = Settings.petSize.scale
        guard let screen = panel.screen,
              let target = WanderPlanner.nextTarget(from: frame.origin, screen: screen.visibleFrame, petSize: frame.size,
                                                    pointer: pointer, frontWindows: windows, scale: scale, using: &random) else {
            logSkip("Trip", panel.screen == nil ? "pet has no display" : "no eligible target; will retry")
            nextTrip = time + retryDelay
            update()
            return
        }
        let duration = WanderPlanner.tripDuration(from: frame.origin, to: target,
                                                   scale: 1, speed: tuning.speed(atSizeScale: scale))
        facing = WanderPlanner.facing(from: frame.origin, toward: target, keeping: facing)
        activity = .trip(Trip(origin: frame.origin, target: target, start: time, duration: duration))
        scheduleFrames()
        panel.petView.setWalking(true, facing: facing)
        if debugLogging { log.info("Trip started") }
    }

    private func startDueActivity(for pet: Pet, at time: TimeInterval) -> Bool {
        if Settings.friendVisits, motionSchedule.takeVisit(at: time) {
            if startVisit(for: pet, windows: windows) { return true }
            motionSchedule.deferVisit(from: time, using: &random)
        }
        guard let name = motionSchedule.takeStunt(at: time, petID: pet.manifest.id, names: pet.stuntNames,
                                                  using: &random) else { return false }
        guard let (frames, spec) = pet.exactClip(named: name) else {
            logSkip("Stunt", "no stunt clip is available")
            return false
        }
        clearActivity()
        let plan = StuntPlan(frames: frames, spec: spec, startX: panel.frame.minX, facing: facing)
        activity = .stunt(Stunt(start: time, plan: plan))
        scheduleFrames()
        panel.petView.playMotionClip([name], facing: facing, start: time)
        return true
    }

    private func startVisit(for pet: Pet, scene: FriendScene? = nil, manual: Bool = false, windows: [CGRect]) -> Bool {
        guard let screen = panel.screen else {
            logSkip("Friend visit", "pet has no display")
            logFriendDebug("startVisit refused: pet has no display")
            return false
        }
        guard let visitor = MotionSchedule.friend(in: pets, excluding: pet.manifest.id, using: &random) else {
            logSkip("Friend visit", "no other pet is available")
            logFriendDebug("startVisit refused: no other pet is available (pets=\(pets.count))")
            return false
        }
        let preferred = PetPanel.size(for: visitor)
        let fit = min(1, screen.visibleFrame.width / preferred.width, screen.visibleFrame.height / preferred.height)
        let size = CGSize(width: preferred.width * fit, height: preferred.height * fit)
        let panels = FriendPanels(pet: visitor, size: size, frames: effects)
        let display = screen.frame
        let front = windows.map { $0.intersection(display) }.filter { !$0.isEmpty }
        let pointer = NSEvent.mouseLocation
        guard let plan = FriendScene.plan(preferred: scene, main: panel.frame, friendSize: size, display: display,
                                          visible: screen.visibleFrame, pointer: pointer, windows: front,
                                          mainInset: panel.petView.groundFraction * panel.frame.height,
                                          friendInset: panels.petView.groundFraction * size.height,
                                          allowOverlap: manual, using: &random) else {
            panels.close()
            logSkip("Friend visit", "no clear path")
            logFriendDebug("startVisit refused: no clear path")
            return false
        }
        clearActivity()
        let time = now
        let visit = Visit(plan: plan, panels: panels, start: time, display: display, manual: manual)
        activity = .visit(visit)
        logFriendDebug("startVisit started: scene=\(plan.scene) duration=\(String(format: "%.2f", plan.duration))s manual=\(manual)")
        let moment = plan.moment(at: 0)
        moveMain(to: moment.main.origin, pointer: pointer)
        panel.petView.playMotionClip(moment.main.cue.clips, facing: moment.main.facing, start: time + moment.beat,
                                     hidden: moment.hidesPets && !effects.isEmpty, overridesWarning: manual)
        panels.show(moment, at: 0, start: time, mainFrame: panel.frame, display: display)
        scheduleFrames()
        return true
    }

    private func advance() {
        guard let activity else { return }
        let time = now
        if time >= nextWindowCheck { readWindows(at: time) }
        switch activity {
        case .trip(let trip):
            if let reason = eligibility.wanderBlock { logScheduleBlock(reason); stop(); return }
            guard let pet = panel.petView.pet else { logSkip("Trip", "no pet is loaded"); stop(); return }
            let progress = (time - trip.start) / trip.duration
            let origin = WanderPlanner.position(from: trip.origin, to: trip.target, progress: progress)
            let pointer = NSEvent.mouseLocation
            if pointerIsNear(pointer, from: panel.frame, to: origin) {
                let frame = panel.frame
                facing = WanderPlanner.facing(from: CGPoint(x: frame.midX, y: frame.midY), toward: pointer, keeping: facing)
                pauseNearPointer(at: time)
                return
            }
            let visitDue = Settings.friendVisits && motionSchedule.isVisitDue(at: time)
            let stuntDue = !pet.stuntNames.isEmpty && motionSchedule.isStuntDue(at: time)
            if visitDue || stuntDue {
                readWindows(at: time)
                if let reason = eligibility.wanderBlock { logScheduleBlock(reason); stop(); return }
                if startDueActivity(for: pet, at: time) { return }
            }
            moveMain(to: origin, pointer: pointer)
            if progress >= 1 { finish(at: time) }
        case .stunt(let stunt): advance(stunt, at: time)
        case .visit(let visit): advance(visit, at: time)
        }
    }

    private func advance(_ stunt: Stunt, at time: TimeInterval) {
        if let reason = eligibility.wanderBlock { logScheduleBlock(reason); stop(); return }
        guard let screen = panel.screen else { logSkip("Stunt", "pet has no display"); stop(); return }
        var stunt = stunt
        let frame = panel.frame
        let step = stunt.plan.step(at: time - stunt.start, from: frame, in: screen.visibleFrame, windows: windows)
        let pointer = NSEvent.mouseLocation
        let traveled = frame.union(CGRect(origin: step.origin, size: frame.size))
        if WanderPlanner.shouldStop(for: pointer, petRect: traveled) { pauseNearPointer(at: time); return }
        moveMain(to: step.origin, pointer: pointer)
        if step.finished { finish(at: time) }
        else { activity = .stunt(stunt) }
    }

    private func advance(_ visit: Visit, at time: TimeInterval) {
        if let reason = visitBlock(visit) {
            logSkip("Friend visit", reason)
            logFriendDebug("visit aborted by eligibility: \(reason)")
            finish(at: time)
            return
        }
        let elapsed = time - visit.start
        guard elapsed < visit.plan.duration else {
            logFriendDebug("visit finished normally: scene=\(visit.plan.scene)")
            finish(at: time)
            return
        }
        let moment = visit.plan.moment(at: elapsed)
        let pointer = NSEvent.mouseLocation
        if !visit.manual {
            let front = windows.map { $0.intersection(visit.display) }.filter { !$0.isEmpty }
            if pointerIsNear(pointer, from: panel.frame, to: moment.main.origin, in: visit.display)
                || pointerIsNear(pointer, from: visit.panels.frame, to: moment.friend.origin, in: visit.display) {
                logFriendDebug("visit aborted: pointer is nearby (\(pointer))")
                pauseNearPointer(at: time)
                return
            }
            guard MotionPath.isClear(from: panel.frame, to: moment.main.origin, windows: front),
                  MotionPath.isClear(from: visit.panels.frame, to: moment.friend.origin, windows: front) else {
                logSkip("Friend visit", "front window blocks the path")
                logFriendDebug("visit aborted: front window blocks the path")
                motionSchedule.retryObstructedVisit(at: time, wasVisiting: true, using: &random)
                finish(at: time)
                return
            }
        }
        moveMain(to: moment.main.origin, pointer: pointer)
        panel.petView.playMotionClip(moment.main.cue.clips, facing: moment.main.facing, start: visit.start + moment.beat,
                                     hidden: moment.hidesPets && !effects.isEmpty, overridesWarning: visit.manual)
        visit.panels.show(moment, at: elapsed, start: visit.start, mainFrame: panel.frame, display: visit.display)
    }

    private func visitBlock(_ visit: Visit) -> String? {
        var current = eligibility
        current.sameDisplay = panel.screen?.frame == visit.display
        return current.visitBlock(manual: visit.manual, continuing: true)
    }

    private func pointerIsNear(_ pointer: CGPoint, from frame: CGRect, to origin: CGPoint,
                               in display: CGRect? = nil) -> Bool {
        let destination = CGRect(origin: origin, size: frame.size)
        if let display {
            return WanderPlanner.shouldStop(for: pointer, petRect: frame, in: display)
                || WanderPlanner.shouldStop(for: pointer, petRect: destination, in: display)
        }
        return WanderPlanner.shouldStop(for: pointer, petRect: frame)
            || WanderPlanner.shouldStop(for: pointer, petRect: destination)
    }

    private func moveMain(to origin: CGPoint, pointer: CGPoint) {
        guard origin != panel.frame.origin else { return }
        originNeedsSave = true
        panel.moveForWander(to: origin, pointer: pointer)
    }

    private func finish(at time: TimeInterval) {
        clearActivity()
        nextTrip = time + WanderPlanner.restDuration(tuning: tuning, using: &random)
        update()
    }

    private func pauseNearPointer(at time: TimeInterval) {
        let wasVisiting: Bool
        if case let .visit(visit) = activity { wasVisiting = !visit.manual } else { wasVisiting = false }
        if Settings.friendVisits {
            motionSchedule.retryObstructedVisit(at: time, wasVisiting: wasVisiting, using: &random)
        }
        let action = switch activity {
        case .trip, nil: "Trip"
        case .stunt: "Stunt"
        case .visit: "Friend visit"
        }
        logSkip(action, "pointer is nearby")
        clearActivity()
        holdUntil = time + WanderPlanner.restDuration(pointerNearby: true, using: &random)
        nextTrip = holdUntil
        update()
    }

    private func clearActivity() {
        timer?.invalidate()
        timer = nil
        wakeAt = nil
        guard let previous = activity else { return }
        activity = nil
        if case let .visit(visit) = previous { visit.panels.close() }
        if now - lastOriginSave >= 30 { saveWalkOrigin() }
        panel.petView.setWalking(false, facing: facing)
        panel.petView.clearMotionClip()
    }

    private func schedule(at deadline: TimeInterval) {
        wakeAt = deadline
        schedule(max(0.001, deadline - now), repeats: false)
    }

    private func scheduleFrames() {
        wakeAt = nil
        nextWindowCheck = now
        schedule(1 / 30, repeats: true)
    }

    private func schedule(_ interval: TimeInterval, repeats: Bool) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: repeats) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                if repeats {
                    self.advance()
                } else {
                    self.timer = nil
                    self.wakeAt = nil
                    self.wake()
                }
            }
        }
        timer.tolerance = min(1, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func readWindows(at time: TimeInterval) {
        let interval: TimeInterval
        if case .trip = activity { interval = 1 }
        else { interval = 0.25 }
        nextWindowCheck = time + interval
        let desktop = desktopWindows()
        windows = desktop.front
        let targetScreens = panel.screen.map { [$0] } ?? NSScreen.screens
        fullScreen = targetScreens.contains { isFullScreen(on: $0, desktop: desktop) }
    }

    private struct DesktopWindows {
        var front: [CGRect] = []
        var normal: [CGRect] = []
        var menuBars: [CGRect] = []
    }

    private func isFullScreen(on screen: NSScreen, desktop: DesktopWindows) -> Bool {
        var safeFrame = screen.frame
        safeFrame.size.height -= screen.safeAreaInsets.top
        return WanderPlanner.topWindowIsFullScreen(windows: desktop.normal, screen: safeFrame, menuBars: desktop.menuBars)
    }

    private func desktopWindows() -> DesktopWindows {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return DesktopWindows() }
        let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
        var desktop = DesktopWindows()
        for window in list {
            guard let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), !rect.isEmpty else { continue }
            let appKit = WanderPlanner.appKitRect(from: rect, primaryHeight: primary.frame.height)
            if layer == 0, let windowPID = window[kCGWindowOwnerPID as String] as? Int32, windowPID != selfPID {
                desktop.normal.append(appKit)
                if windowPID == owner { desktop.front.append(appKit) }
            } else if layer == menuBarLayer, window[kCGWindowOwnerName as String] as? String == "Window Server" {
                desktop.menuBars.append(appKit)
            }
        }
        return desktop
    }
}
