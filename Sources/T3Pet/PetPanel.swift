import AppKit
import T3PetCore

@MainActor
final class PetPanel: NSPanel {
    let petView = PetView()
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?

    private var globalMouse: Any?
    private var localMouse: Any?
    private var press: (mouse: CGPoint, origin: CGPoint)?
    private var dragging = false
    private var isHovering = false
    private var isPointerNear = false

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        contentView = petView
        petView.onFrame = { [weak self] in
            guard let self, self.isPointerNear || self.isHovering else { return }
            self.updateMouse()
        }
        petView.onMouseDown = { [weak self] _ in self?.beginPress() }
        petView.onMouseDragged = { [weak self] _ in self?.movePress() }
        petView.onMouseUp = { [weak self] _ in self?.endPress() }
        petView.onContextMenu = { [weak self] event in self?.onContextMenu?(event) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func resize(for pet: Pet) {
        let size = pet.manifest.size ?? [96, 84]
        let scale = CGFloat(pet.manifest.scale ?? 1) * Settings.petSize.scale
        let screen = screen ?? NSScreen.main
        let width = CGFloat(size[0]) * scale
        let height = CGFloat(size[1]) * scale
        let available = screen?.visibleFrame.size ?? CGSize(width: width, height: height)
        let fit = min(1, available.width / width, available.height / height)
        setContentSize(CGSize(width: width * fit, height: height * fit))
        place(saved: Settings.origin)
    }

    func place(saved: CGPoint?) {
        guard let main = NSScreen.main ?? NSScreen.screens.first else { return }
        let origin = Placement.clampedOrigin(saved: saved, petSize: frame.size,
                                             screens: NSScreen.screens.map(\.frame), main: main.visibleFrame)
        setFrameOrigin(origin)
        updateMouse()
    }

    func show() {
        guard !isVisible else { return }
        place(saved: Settings.origin)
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

    private func updateMouse() {
        guard isVisible, press == nil else { return }
        let location = NSEvent.mouseLocation
        isPointerNear = frame.insetBy(dx: -4, dy: -4).contains(location)
        let ignore = !isPointerNear || !petView.takesMouse(at: petView.convert(convertPoint(fromScreen: location), from: nil))
        if ignoresMouseEvents != ignore { ignoresMouseEvents = ignore }
        setHovering(!ignore)
    }

    private func beginPress() {
        setHovering(false)
        press = (NSEvent.mouseLocation, frame.origin)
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
            Settings.origin = frame.origin
        } else {
            updateMouse()
            onClick?()
        }
    }
}
