import AppKit
import ImageIO
import T3PetCore

@MainActor
final class PetView: NSView {
    private struct Frame {
        let image: CGImage
        let pixels: Data?
        let stride: Int
        let textRect: CGRect?

        init?(_ image: CGImage, textRect: CGRect? = nil) {
            self.image = image
            self.textRect = textRect
            if textRect != nil {
                stride = 0
                pixels = nil
                return
            }
            guard let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let bytes = bitmap.data else { return nil }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            stride = bitmap.bytesPerRow
            pixels = Data(bytes: bytes, count: stride * image.height)
        }

        func contains(_ point: CGPoint, in bounds: CGRect, mirrored: Bool) -> Bool {
            guard bounds.contains(point), !bounds.isEmpty else { return false }
            let normalized = CGPoint(x: (point.x - bounds.minX) / bounds.width,
                                     y: (point.y - bounds.minY) / bounds.height)
            if let textRect { return textRect.contains(normalized) }
            guard let pixels else { return false }
            return SpriteHitTest.contains(normalized, pixels: pixels, width: image.width, height: image.height,
                                          stride: stride, mirrored: mirrored)
        }

        var groundFraction: CGFloat {
            if let textRect { return textRect.minY }
            guard let pixels else { return 0 }
            for row in (0..<image.height).reversed() {
                for column in 0..<image.width where pixels[row * stride + column * 4 + 3] >= 26 {
                    return CGFloat(image.height - 1 - row) / CGFloat(image.height)
                }
            }
            return 0
        }
    }

    private struct MotionClip: Equatable {
        let name: String
        let facing: WanderPlanner.Facing
        let start: TimeInterval
        let hidden: Bool
        let state: ThreadState
        let overridesWarning: Bool
    }

    var onFrame: (() -> Void)?
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    var onWanderEligibilityChanged: (() -> Void)?
    private(set) var allowsWandering = false

    private(set) var pet: Pet?
    private(set) var groundFraction: CGFloat = 0
    private var clips: [String: [Frame]] = [:]
    private var motionClip: MotionClip?
    private var currentFrame: Frame?
    private let spriteLayer = CALayer()
    private let badgeLayer = CALayer()
    private let warningLayer = CALayer()
    private var frameTimer: Timer?
    private var frameInterval: TimeInterval?
    private var transitionTimer: Timer?
    private var transitionDeadline: TimeInterval?
    private(set) var state: ThreadState = .idle
    private var stateStart = ProcessInfo.processInfo.systemUptime
    private var warningStart: TimeInterval?
    var hasWarning: Bool { warningStart != nil }
    private var showEnter = false
    private var running = false
    private var reduceMotion = false
    private var needsInputCount = 0
    private var walkStart: TimeInterval?
    private var facing = WanderPlanner.Facing.right
    private var mirrored = false
    private let allowsIdleSleep: Bool
    package var hasTransitionTimer: Bool { transitionTimer != nil }

    override convenience init(frame: NSRect) {
        self.init(frame: frame, allowsIdleSleep: true)
    }

    init(frame: NSRect, allowsIdleSleep: Bool) {
        self.allowsIdleSleep = allowsIdleSleep
        super.init(frame: frame)
        wantsLayer = true
        spriteLayer.actions = ["contents": NSNull(), "magnificationFilter": NSNull()]
        for child in [spriteLayer, badgeLayer, warningLayer] { layer?.addSublayer(child) }
        badgeLayer.isHidden = true
        warningLayer.isHidden = true
        layoutLayers()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    private func layoutLayers() {
        withoutAnimation {
            spriteLayer.bounds = CGRect(origin: .zero, size: bounds.size)
            spriteLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            badgeLayer.frame = badge
            warningLayer.frame = warningBadge
        }
    }

    private func withoutAnimation(_ update: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        update()
        CATransaction.commit()
    }

    func setPet(_ pet: Pet) {
        self.pet = pet
        clips.removeAll()
        groundFraction = frames(for: .idle, pet: pet).first?.groundFraction ?? 0
        if state == .ready { stateStart = ProcessInfo.processInfo.systemUptime }
        spriteLayer.magnificationFilter = pet.manifest.kind == .sprite ? .nearest : .linear
        refresh(hitAreaChanged: updateBadges())
    }

    func setState(_ state: ThreadState, needsInputCount: Int, warning: Bool) {
        guard state != self.state || warning != (warningStart != nil) || needsInputCount != self.needsInputCount else { return }
        if state != self.state {
            self.state = state
            stateStart = ProcessInfo.processInfo.systemUptime
            showEnter = walkStart == nil && motionClip == nil
        }
        self.needsInputCount = needsInputCount
        warningStart = warning ? warningStart ?? ProcessInfo.processInfo.systemUptime : nil
        refresh(hitAreaChanged: updateBadges())
    }

    func setRunning(_ value: Bool) {
        if value && !running && state == .ready { stateStart = ProcessInfo.processInfo.systemUptime }
        running = value
        refresh()
    }

    func setWalking(_ value: Bool, facing: WanderPlanner.Facing) {
        guard value != (walkStart != nil) || facing != self.facing else { return }
        self.facing = facing
        walkStart = value ? walkStart ?? ProcessInfo.processInfo.systemUptime : nil
        refresh()
    }

    func playMotionClip(_ names: [String], facing: WanderPlanner.Facing, start: TimeInterval, hidden: Bool = false,
                        overridesWarning: Bool = false) {
        guard let pet, let name = names.first(where: { pet.exactClip(named: $0) != nil }) else { return }
        let clip = MotionClip(name: name, facing: facing, start: start, hidden: hidden, state: state,
                              overridesWarning: overridesWarning)
        guard clip != motionClip else { return }
        motionClip = clip
        refresh()
    }

    func clearMotionClip() {
        guard motionClip != nil else { return }
        motionClip = nil
        refresh()
    }

    func updateMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        refresh(hitAreaChanged: updateBadges())
    }

    private func refresh(hitAreaChanged: Bool = false) {
        guard running, let pet else {
            scheduleFrames(every: nil)
            scheduleTransition(at: nil, now: 0)
            setWanderEligibility(false)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - stateStart
        var key = PetClipKey.for(state)
        var clipStart = stateStart
        var next = Double.infinity
        if !reduceMotion, showEnter, let spec = pet.manifest.states[PetClipKey.enter.rawValue] {
            let duration = Double(frames(for: .enter, pet: pet).count) / spec.fps
            if elapsed < duration {
                key = .enter
                next = stateStart + duration
            } else {
                clipStart += duration
            }
        }
        if (key == .idle && allowsIdleSleep) || key == .ready {
            let duration: TimeInterval
            if key == .idle {
                duration = 600
            } else {
                let (_, spec) = pet.clip(for: .ready)
                duration = max(3, Double(frames(for: .ready, pet: pet).count) / spec.fps)
            }
            let deadline = (key == .idle ? stateStart : clipStart) + duration
            if now >= deadline {
                key = key == .idle ? .sleeping : .idle
                clipStart = deadline
            } else {
                next = deadline
            }
        }
        if let warningStart, !reduceMotion, key != .enter, key != .ready, key != .needs_input,
           pet.manifest.states[PetClipKey.warning.rawValue] != nil {
            let cycleStart = warningStart + floor((now - warningStart) / 10) * 10
            let phase = now - cycleStart
            if phase < 2 {
                key = .warning
                clipStart = cycleStart
                next = min(next, cycleStart + 2)
            } else {
                next = min(next, cycleStart + 10)
            }
        }

        let eligible = WanderPlanner.canWander(state: state, displaying: key, warning: warningStart != nil)
        if eligible, let walkStart, pet.manifest.states[PetClipKey.walk.rawValue] != nil {
            key = .walk
            clipStart = walkStart
        }
        let motion = motionClip.flatMap { $0.state == state && (warningStart == nil || $0.overridesWarning) ? $0 : nil }
        let mirror = (motion?.facing ?? (eligible ? facing : .right)) == .left && pet.manifest.kind == .sprite
        let mirrorChanged = mirror != mirrored
        if mirrorChanged {
            mirrored = mirror
            withoutAnimation { spriteLayer.transform = CATransform3DMakeScale(mirror ? -1 : 1, 1, 1) }
        }
        let clip = motion.flatMap { pet.exactClip(named: $0.name) } ?? pet.clip(for: key)
        let frames = frames(named: motion?.name ?? key.rawValue, clip: clip, pet: pet)
        let (_, spec) = clip
        if let motion { clipStart = motion.start }
        let looping = (motion != nil || key != .enter) && spec.loop
        let index = reduceMotion ? 0 : AnimationClock.frameIndex(elapsed: now - clipStart, fps: spec.fps, count: frames.count, loop: looping)
        let frame = frames.isEmpty ? nil : frames[index]
        let frameChanged = currentFrame?.image !== frame?.image
        if frameChanged {
            currentFrame = frame
            spriteLayer.contents = frame?.image
        }
        let hidden = motion?.hidden == true
        let visibilityChanged = spriteLayer.isHidden != hidden
        if visibilityChanged { withoutAnimation { spriteLayer.isHidden = hidden } }
        if frameChanged || hitAreaChanged || mirrorChanged || visibilityChanged { onFrame?() }
        let animates = !hidden && !reduceMotion && frames.count > 1 && (looping || index < frames.count - 1)
        let interval = 1 / spec.fps
        scheduleFrames(every: animates && interval.isFinite ? max(0.001, interval) : nil)
        scheduleTransition(at: next.isFinite ? next : nil, now: now)
        setWanderEligibility(eligible)
    }

    private func setWanderEligibility(_ value: Bool) {
        guard value != allowsWandering else { return }
        allowsWandering = value
        onWanderEligibilityChanged?()
    }

    private func scheduleFrames(every interval: TimeInterval?) {
        guard interval != frameInterval else { return }
        frameTimer?.invalidate()
        frameTimer = nil
        frameInterval = interval
        if let interval { frameTimer = makeTimer(interval, repeats: true) }
    }

    private func scheduleTransition(at deadline: TimeInterval?, now: TimeInterval) {
        guard deadline != transitionDeadline else { return }
        transitionTimer?.invalidate()
        transitionTimer = nil
        transitionDeadline = deadline
        if let deadline { transitionTimer = makeTimer(max(0.001, deadline - now), repeats: false) }
    }

    private func makeTimer(_ interval: TimeInterval, repeats: Bool) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { [weak self] _ in
            MainActor.assumeIsolated {
                if !repeats { self?.transitionDeadline = nil }
                self?.refresh()
            }
        }
        if repeats { timer.tolerance = interval * 0.1 }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func frames(for key: PetClipKey, pet: Pet) -> [Frame] {
        frames(named: key.rawValue, clip: pet.clip(for: key), pet: pet)
    }

    private func frames(named name: String, clip: (PetFrames, ClipSpec), pet: Pet) -> [Frame] {
        if let cached = clips[name] { return cached }
        let (frames, spec) = clip
        let loaded: [Frame]
        switch frames {
        case let .sprite(sheet, size, count):
            if let source = CGImageSourceCreateWithURL(sheet as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                loaded = (0..<count).compactMap { index in
                    image.cropping(to: CGRect(origin: CGPoint(x: CGFloat(index) * size.width, y: 0), size: size))
                        .flatMap { Frame($0) }
                }
            } else {
                loaded = []
            }
        case let .ascii(texts):
            let size = pet.manifest.size ?? [96, 84]
            let raster = CGSize(width: size[0], height: size[1])
            let lines = texts.flatMap { $0.components(separatedBy: "\n") }
            let columns = max(1, lines.map(\.count).max() ?? 1)
            let rows = max(1, texts.map { $0.components(separatedBy: "\n").count }.max() ?? 1)
            let fontSize = min(raster.width / (CGFloat(columns) * 0.65), raster.height / (CGFloat(rows) * 1.3))
            let color = Self.color(spec.color ?? pet.manifest.color)
            loaded = texts.compactMap { Self.asciiFrame($0, size: raster, fontSize: fontSize, color: color) }
        }
        clips[name] = loaded
        return loaded
    }

    private static func asciiFrame(_ text: String, size: CGSize, fontSize: CGFloat, color: NSColor) -> Frame? {
        let scale: CGFloat = 3
        guard size.width <= 2048, size.height <= 2048,
              let bitmap = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color, .strokeColor: NSColor.black, .strokeWidth: -4,
        ])
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let textSize = attributed.boundingRect(with: size, options: options).size
        let rect = CGRect(x: (size.width - ceil(textSize.width)) / 2, y: (size.height - ceil(textSize.height)) / 2,
                          width: min(size.width, ceil(textSize.width) + 1), height: min(size.height, ceil(textSize.height) + 1))
        attributed.draw(with: rect, options: options)
        NSGraphicsContext.restoreGraphicsState()
        let normalized = CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                                width: rect.width / size.width, height: rect.height / size.height)
        return bitmap.makeImage().flatMap { Frame($0, textRect: normalized) }
    }

    private static func color(_ hex: String?) -> NSColor {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else { return .white }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private var badge: CGRect { CGRect(x: bounds.maxX - 22, y: bounds.maxY - 22, width: 20, height: 20) }
    private var warningBadge: CGRect { CGRect(x: bounds.minX + 2, y: bounds.maxY - 20, width: 18, height: 18) }
    private var showsWarningBadge: Bool {
        warningStart != nil && (reduceMotion || state == .needsInput || pet?.manifest.states[PetClipKey.warning.rawValue] == nil)
    }

    private var badgeText: String?

    private func updateBadges() -> Bool {
        let text = needsInputCount > 0 ? (needsInputCount > 99 ? "99+" : String(needsInputCount)) : nil
        let showWarning = showsWarningBadge
        guard text != badgeText || warningLayer.isHidden == showWarning else { return false }
        withoutAnimation {
            if text != badgeText {
                badgeText = text
                badgeLayer.contents = text.flatMap { badgeImage($0, size: badge.size, color: .systemRed, textColor: .white) }
                badgeLayer.isHidden = text == nil
            }
            if showWarning && warningLayer.contents == nil {
                warningLayer.contents = badgeImage("!", size: warningBadge.size, color: .systemYellow, textColor: .black)
            }
            warningLayer.isHidden = !showWarning
        }
        return true
    }

    private func badgeImage(_ text: String, size: CGSize, color: NSColor, textColor: NSColor) -> CGImage? {
        let scale: CGFloat = 3
        guard let bitmap = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        drawBadge(text, in: CGRect(origin: .zero, size: size), color: color, textColor: textColor)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.makeImage()
    }

    private func drawBadge(_ text: String, in rect: CGRect, color: NSColor, textColor: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: text.count > 2 ? 8 : 11, weight: .bold), .foregroundColor: textColor,
        ])
        label.draw(at: CGPoint(x: rect.midX - label.size().width / 2, y: rect.midY - label.size().height / 2))
    }

    func takesMouse(at point: CGPoint) -> Bool {
        (!spriteLayer.isHidden && (currentFrame?.contains(point, in: bounds, mirrored: mirrored) ?? false))
            || (needsInputCount > 0 && NSBezierPath(ovalIn: badge).contains(point))
            || (showsWarningBadge && NSBezierPath(ovalIn: warningBadge).contains(point))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        takesMouse(at: convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }
    override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }
}
