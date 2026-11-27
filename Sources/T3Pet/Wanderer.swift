import AppKit
import T3PetCore

@MainActor
final class Wanderer {
    private struct Trip {
        let origin: CGPoint
        let target: CGPoint
        let start: TimeInterval
        let duration: TimeInterval
    }

    private unowned let panel: PetPanel
    private var random = SystemRandomNumberGenerator()
    private var timer: Timer?
    private var trip: Trip?
    private var nextTrip: TimeInterval = 0
    private var dragPause: TimeInterval = 0
    private var nextWindowCheck: TimeInterval = 0
    private let retryDelay: TimeInterval = 5
    private var lastOriginSave: TimeInterval = -.infinity
    private var originNeedsSave = false
    private var facing = WanderPlanner.Facing.right

    init(panel: PetPanel) { self.panel = panel }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func prepareToRun() {
        nextTrip = now + WanderPlanner.firstDelay
    }

    func dropped() {
        dragPause = now + WanderPlanner.dropDelay
        update()
    }

    func update() {
        guard Settings.wander else {
            stop()
            facing = .right
            panel.petView.setWalking(false, facing: facing)
            return
        }
        guard panel.isVisible, panel.petView.allowsWandering, !panel.isInteracting else {
            stop()
            return
        }
        guard timer == nil else { return }
        schedule(max(0.001, max(nextTrip, dragPause) - now), repeats: false)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        guard trip != nil else { return }
        trip = nil
        if now - lastOriginSave >= 30 { saveWalkOrigin() }
        panel.petView.setWalking(false, facing: facing)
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
        guard trip != nil else { return }
        nextWindowCheck = now + 1
        if isFullScreen(frontWindows()) { finishTrip(rest: retryDelay) }
    }

    private func startTrip() {
        guard Settings.wander, panel.isVisible, panel.petView.allowsWandering, !panel.isInteracting else { return }
        let frame = panel.frame
        let pointer = NSEvent.mouseLocation
        let scale = Settings.petSize.scale
        guard !WanderPlanner.shouldStop(for: pointer, petRect: frame) else {
            pause(for: WanderPlanner.restDuration(pointerNearby: true, using: &random))
            return
        }
        guard let screen = panel.screen,
              let target = target(on: screen, from: frame, pointer: pointer, scale: scale) else {
            pause(for: retryDelay)
            return
        }

        let start = now
        let duration = WanderPlanner.tripDuration(from: frame.origin, to: target, scale: scale)
        trip = Trip(origin: frame.origin, target: target, start: start, duration: duration)
        nextWindowCheck = start + 1
        facing = WanderPlanner.facing(from: frame.origin, toward: target, keeping: facing)
        schedule(1 / 30, repeats: true)
        panel.petView.setWalking(true, facing: facing)
    }

    private func target(on screen: NSScreen, from frame: CGRect, pointer: CGPoint, scale: CGFloat) -> CGPoint? {
        let windows = frontWindows()
        guard !isFullScreen(windows) else { return nil }
        return WanderPlanner.nextTarget(from: frame.origin, screen: screen.visibleFrame, petSize: frame.size,
                                        pointer: pointer, frontWindows: windows, scale: scale, using: &random)
    }

    private func advance() {
        guard let trip else { return }
        let time = now
        let progress = (time - trip.start) / trip.duration
        let origin = WanderPlanner.position(from: trip.origin, to: trip.target, progress: progress)
        let frame = panel.frame
        let pointer = NSEvent.mouseLocation
        if WanderPlanner.shouldStop(for: pointer, petRect: frame)
            || WanderPlanner.shouldStop(for: pointer, petRect: CGRect(origin: origin, size: frame.size)) {
            facing = WanderPlanner.facing(from: CGPoint(x: frame.midX, y: frame.midY), toward: pointer, keeping: facing)
            finishTrip(rest: WanderPlanner.restDuration(pointerNearby: true, using: &random))
            return
        }
        if time >= nextWindowCheck {
            checkFrontWindow()
            guard self.trip != nil else { return }
        }
        if origin != frame.origin { originNeedsSave = true }
        panel.moveForWander(to: origin, pointer: pointer)
        if progress >= 1 { finishTrip(rest: WanderPlanner.restDuration(using: &random)) }
    }

    private func finishTrip(rest: TimeInterval) {
        stop()
        pause(for: rest)
    }

    private func pause(for delay: TimeInterval) {
        nextTrip = now + delay
        update()
    }

    private func schedule(_ interval: TimeInterval, repeats: Bool) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: repeats) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                if repeats {
                    self.advance()
                } else {
                    self.timer = nil
                    self.startTrip()
                }
            }
        }
        timer.tolerance = min(1, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func isFullScreen(_ windows: [CGRect]) -> Bool {
        let screens = NSScreen.screens.map { screen in
            var frame = screen.frame
            frame.size.height -= screen.safeAreaInsets.top
            return frame
        }
        return WanderPlanner.isFullScreen(frontWindows: windows, screens: screens)
    }

    private func frontWindows() -> [CGRect] {
        guard let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              owner != ProcessInfo.processInfo.processIdentifier, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? Int32 == owner,
                  window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowAlpha as String] as? Double != 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), !rect.isEmpty else { return nil }
            return WanderPlanner.appKitRect(from: rect, primaryHeight: primary.frame.height)
        }
    }
}
