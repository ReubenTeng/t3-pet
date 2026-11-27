import AppKit
import SwiftUI

@MainActor
final class TrayPanel: NSPanel {
    private weak var pet: PetPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show(nextTo pet: PetPanel, content: some View) {
        guard !isVisible, pet.isVisible, let screen = pet.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let size = CGSize(width: min(360, area.width), height: min(490, area.height))
        let petFrame = pet.frame
        let left = petFrame.minX - area.minX
        let right = area.maxX - petFrame.maxX
        let idealX = left > right ? petFrame.minX - size.width - 8 : petFrame.maxX + 8
        let origin = CGPoint(x: min(max(idealX, area.minX), area.maxX - size.width),
                             y: min(max(petFrame.maxY - size.height, area.minY), area.maxY - size.height))
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        host.sizingOptions = []
        contentView = host
        setFrame(CGRect(origin: origin, size: size), display: false)
        self.pet = pet
        makeKeyAndOrderFront(nil)
        pet.isTrayVisible = true

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53, isKeyWindow { dismiss(); return nil }
            } else if event.window !== self && !(event.window === self.pet && event.type == .leftMouseDown) {
                dismiss()
            }
            return event
        }
    }

    func dismiss() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        orderOut(nil)
        contentView = nil
        pet?.isTrayVisible = false
        pet = nil
    }
}
