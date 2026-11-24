import AppKit
import ImageIO
import T3PetCore

@MainActor
final class PetView: NSView {
    private struct Frame {
        let image: CGImage
        let pixels: Data
        let stride: Int

        init?(_ image: CGImage) {
            guard let bitmap = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let bytes = bitmap.data else { return nil }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            self.image = image
            stride = bitmap.bytesPerRow
            pixels = Data(bytes: bytes, count: stride * image.height)
        }

        func contains(_ point: CGPoint, in bounds: CGRect) -> Bool {
            guard bounds.contains(point) else { return false }
            let column = min(image.width - 1, Int((point.x - bounds.minX) / bounds.width * CGFloat(image.width)))
            let row = max(0, image.height - 1 - Int((point.y - bounds.minY) / bounds.height * CGFloat(image.height)))
            return pixels[row * stride + column * 4 + 3] >= 26
        }
    }

    var onFrame: (() -> Void)?
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?

    private var pet: Pet?
    private var clips: [PetClipKey: [Frame]] = [:]
    private var currentFrame: Frame?
    private var timer: Timer?
    private var state: ThreadState = .idle
    private var stateStart = ProcessInfo.processInfo.systemUptime
    private var warningStart: TimeInterval?
    private var showEnter = false
    private var running = false
    private var reduceMotion = false
    private var needsInputCount = 0

    func setPet(_ pet: Pet) {
        self.pet = pet
        clips.removeAll()
        refresh()
    }

    func setState(_ state: ThreadState, needsInputCount: Int, warning: Bool) {
        guard state != self.state || warning != (warningStart != nil) || needsInputCount != self.needsInputCount else { return }
        if state != self.state {
            self.state = state
            stateStart = ProcessInfo.processInfo.systemUptime
            showEnter = true
        }
        self.needsInputCount = needsInputCount
        warningStart = warning ? warningStart ?? ProcessInfo.processInfo.systemUptime : nil
        refresh(redraw: true)
    }

    func setRunning(_ value: Bool) {
        running = value
        refresh()
    }

    func updateMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        refresh(redraw: true)
    }

    private func refresh(redraw: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard running, let pet else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - stateStart
        var key = PetClipKey.for(state == .idle && elapsed >= 600 && !reduceMotion ? .sleeping : state)
        var clipElapsed = key == .sleeping && state == .idle ? elapsed - 600 : elapsed
        var next = state == .idle && elapsed < 600 ? 600 - elapsed : Double.infinity
        if !reduceMotion, showEnter, let spec = pet.manifest.states[PetClipKey.enter.rawValue] {
            let duration = Double(frames(for: .enter, pet: pet).count) / spec.fps
            if elapsed < duration {
                key = .enter
                clipElapsed = elapsed
                next = min(next, duration - elapsed)
            } else {
                clipElapsed = max(0, clipElapsed - duration)
            }
        }
        if let warningStart, !reduceMotion, key != .enter, pet.manifest.states[PetClipKey.warning.rawValue] != nil {
            let phase = (now - warningStart).truncatingRemainder(dividingBy: 10)
            if phase < 2 {
                key = .warning
                clipElapsed = phase
                next = min(next, 2 - phase)
            } else {
                next = min(next, 10 - phase)
            }
        }

        let frames = frames(for: key, pet: pet)
        let (_, spec) = pet.clip(for: key)
        let looping = key != .enter && spec.loop
        let index = reduceMotion ? 0 : AnimationClock.frameIndex(elapsed: clipElapsed, fps: spec.fps, count: frames.count, loop: looping)
        let frame = frames.isEmpty ? nil : frames[index]
        if redraw || currentFrame?.image !== frame?.image {
            currentFrame = frame
            needsDisplay = true
            onFrame?()
        }
        guard !reduceMotion else { return }
        if frames.count > 1 && (looping || index < frames.count - 1) {
            next = min(next, (floor(clipElapsed * spec.fps) + 1) / spec.fps - clipElapsed)
        }
        guard next.isFinite else { return }
        let timer = Timer(timeInterval: max(next, 0.001), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = min(0.01, max(0, next * 0.1))
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func frames(for key: PetClipKey, pet: Pet) -> [Frame] {
        if let cached = clips[key] { return cached }
        let (frames, spec) = pet.clip(for: key)
        let loaded: [Frame]
        switch frames {
        case let .sprite(sheet, size, count):
            if let source = CGImageSourceCreateWithURL(sheet as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                loaded = (0..<count).compactMap { index in
                    image.cropping(to: CGRect(origin: CGPoint(x: CGFloat(index) * size.width, y: 0), size: size)).flatMap(Frame.init)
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
        clips[key] = loaded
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
            .foregroundColor: color, .strokeColor: NSColor.black, .strokeWidth: -12,
        ])
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let textSize = attributed.boundingRect(with: size, options: options).size
        let rect = CGRect(x: (size.width - ceil(textSize.width)) / 2, y: (size.height - ceil(textSize.height)) / 2,
                          width: min(size.width, ceil(textSize.width) + 1), height: min(size.height, ceil(textSize.height) + 1))
        attributed.draw(with: rect, options: options)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.makeImage().flatMap(Frame.init)
    }

    private static func color(_ hex: String?) -> NSColor {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else { return .white }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private var badge: CGRect { CGRect(x: bounds.maxX - 22, y: bounds.maxY - 22, width: 20, height: 20) }
    private var warningBadge: CGRect { CGRect(x: bounds.minX + 2, y: bounds.maxY - 20, width: 18, height: 18) }
    private var showsWarningBadge: Bool {
        warningStart != nil && (reduceMotion || pet?.manifest.states[PetClipKey.warning.rawValue] == nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let currentFrame, let context = NSGraphicsContext.current?.cgContext {
            context.interpolationQuality = pet?.manifest.kind == .sprite ? .none : .high
            context.draw(currentFrame.image, in: bounds)
        }
        if needsInputCount > 0 {
            drawBadge(needsInputCount > 99 ? "99+" : String(needsInputCount), in: badge, color: .systemRed, textColor: .white)
        }
        if showsWarningBadge { drawBadge("!", in: warningBadge, color: .systemYellow, textColor: .black) }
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
        (currentFrame?.contains(point, in: bounds) ?? false)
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
