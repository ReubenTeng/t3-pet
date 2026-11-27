import AppKit
import T3PetCore

@MainActor
class PetOverlayPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class PetPanel: PetOverlayPanel {
    let petView = PetView()
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    private(set) lazy var wanderer = Wanderer(panel: self)
    var isInteracting: Bool { press != nil || trackingMenu || isTrayVisible }
    var isTrayVisible = false {
        didSet { if oldValue != isTrayVisible { wanderer.update() } }
    }

    private var preferredSize = CGSize(width: 64, height: 64)
    private var hasPlaced = false
    private var preferredOrigin: CGPoint? { hasPlaced ? frame.origin : Settings.origin }
    private var globalMouse: Any?
    private var localMouse: Any?
    private var press: (mouse: CGPoint, origin: CGPoint)?
    private var dragging = false
    private var trackingMenu = false
    private var afterMenu: (() -> Void)?
    private var isHovering = false
    private var isPointerNear = false

    init() {
        super.init(size: CGSize(width: 64, height: 64))
        acceptsMouseMovedEvents = true
        contentView = petView
        petView.onFrame = { [weak self] in
            guard let self, self.isPointerNear || self.isHovering else { return }
            self.updateMouse()
        }
        petView.onMouseDown = { [weak self] _ in self?.beginPress() }
        petView.onMouseDragged = { [weak self] _ in self?.movePress() }
        petView.onMouseUp = { [weak self] _ in self?.endPress() }
        petView.onContextMenu = { [weak self] event in
            guard let self else { return }
            trackingMenu = true
            wanderer.update()
            onContextMenu?(event)
            trackingMenu = false
            let pending = afterMenu
            afterMenu = nil
            wanderer.update()
            pending?()
        }
        petView.onWanderEligibilityChanged = { [weak self] in self?.wanderer.update() }
    }

    func performAfterMenu(_ action: @escaping () -> Void) {
        if trackingMenu {
            afterMenu = action
        } else {
            action()
        }
    }

    func setState(_ state: ThreadState, needsInputCount: Int, warning: Bool) {
        let previous = petView.state
        let warningChanged = warning != petView.hasWarning
        if state == .running, previous != .running { wanderer.prepareToRun() }
        petView.setState(state, needsInputCount: needsInputCount, warning: warning)
        if previous != state || warningChanged { wanderer.update() }
        if previous == .running, state != .running { wanderer.saveWalkOrigin() }
    }

    func resize(for pet: Pet) {
        wanderer.stop()
        preferredSize = Self.size(for: pet)
        place(saved: preferredOrigin)
    }

    static func size(for pet: Pet) -> CGSize {
        let size = pet.manifest.size ?? [96, 84]
        let scale = CGFloat(pet.manifest.scale ?? 1) * Settings.petSize.scale
        return CGSize(width: CGFloat(size[0]) * scale, height: CGFloat(size[1]) * scale)
    }

    private func place(saved: CGPoint?) {
        guard let main = NSScreen.main ?? NSScreen.screens.first else { return }
        var screen: NSScreen?
        if let saved {
            let savedFrame = CGRect(origin: saved, size: frame.size)
            var largestArea: CGFloat = 0
            for candidate in NSScreen.screens {
                let overlap = savedFrame.intersection(candidate.frame)
                guard !overlap.isEmpty else { continue }
                let area = overlap.width * overlap.height
                if area > largestArea {
                    screen = candidate
                    largestArea = area
                }
            }
        }
        let bounds = (screen ?? main).visibleFrame
        let scale = min(1, bounds.width / preferredSize.width, bounds.height / preferredSize.height)
        let size = CGSize(width: preferredSize.width * scale, height: preferredSize.height * scale)
        let origin = if let saved, screen != nil {
            Placement.clampedOrigin(saved, petSize: size, in: bounds)
        } else {
            Placement.clampedOrigin(saved: nil, petSize: size, screens: [], main: bounds)
        }
        setFrame(CGRect(origin: origin, size: size), display: false)
        hasPlaced = true
        updateMouse()
    }

    func screenParametersChanged() {
        guard isVisible else { return }
        wanderer.resetEnvironment()
        place(saved: frame.origin)
        if press != nil { press = (NSEvent.mouseLocation, frame.origin) }
        wanderer.saveOrigin()
        wanderer.update()
    }

    func moveForWander(to origin: CGPoint, pointer: CGPoint) {
        setFrameOrigin(origin)
        updateMouse(at: pointer)
    }

    func show() {
        guard !isVisible else { return }
        place(saved: preferredOrigin)
        orderFrontRegardless()
        petView.setRunning(true)
        globalMouse = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouse() }
        }
        localMouse = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.updateMouse()
            return event
        }
        updateMouse()
    }

    func hide() {
        wanderer.stop()
        wanderer.saveWalkOrigin()
        petView.setRunning(false)
        if let globalMouse { NSEvent.removeMonitor(globalMouse) }
        if let localMouse { NSEvent.removeMonitor(localMouse) }
        globalMouse = nil
        localMouse = nil
        press = nil
        dragging = false
        setHovering(false)
        orderOut(nil)
    }

    private func updateMouse(at location: CGPoint = NSEvent.mouseLocation) {
        guard isVisible, press == nil else { return }
        isPointerNear = frame.insetBy(dx: -4, dy: -4).contains(location)
        let ignore = !isPointerNear || !petView.takesMouse(at: petView.convert(convertPoint(fromScreen: location), from: nil))
        if ignoresMouseEvents != ignore { ignoresMouseEvents = ignore }
        setHovering(!ignore)
    }

    private func beginPress() {
        setHovering(false)
        press = (NSEvent.mouseLocation, frame.origin)
        wanderer.update()
    }

    private func setHovering(_ value: Bool) {
        guard value != isHovering else { return }
        isHovering = value
        onHover?(value)
    }

    private func movePress() {
        guard let press else { return }
        let mouse = NSEvent.mouseLocation
        let horizontal = mouse.x - press.mouse.x
        let vertical = mouse.y - press.mouse.y
        guard dragging || hypot(horizontal, vertical) > 3 else { return }
        dragging = true
        setFrameOrigin(CGPoint(x: press.origin.x + horizontal, y: press.origin.y + vertical))
    }

    private func endPress() {
        guard press != nil else { return }
        press = nil
        if dragging {
            dragging = false
            place(saved: frame.origin)
            wanderer.saveOrigin()
            wanderer.dropped()
        } else {
            updateMouse()
            onClick?()
            wanderer.update()
        }
    }
}
