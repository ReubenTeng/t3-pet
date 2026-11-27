import AppKit
import ImageIO
import T3PetCore

@MainActor
final class FriendPanels {
    let petView: PetView
    private let friend: PetOverlayPanel
    private let effect = PetOverlayPanel(size: CGSize(width: 1, height: 1))
    private let effectView = NSView()
    private let displayMask = CALayer()
    private let frames: [CGImage]
    private var reduceMotion = false

    var frame: CGRect { friend.frame }

    init(pet: Pet, size: CGSize, frames: [CGImage]) {
        self.frames = frames
        friend = PetOverlayPanel(size: size)
        petView = PetView(frame: CGRect(origin: .zero, size: size))
        petView.setPet(pet)
        friend.contentView = petView
        friend.ignoresMouseEvents = true
        friend.isReleasedWhenClosed = false
        displayMask.backgroundColor = NSColor.black.cgColor
        petView.layer?.mask = displayMask
        effectView.wantsLayer = true
        effectView.layer?.magnificationFilter = .nearest
        effectView.layer?.minificationFilter = .nearest
        effect.contentView = effectView
        effect.ignoresMouseEvents = true
        effect.isReleasedWhenClosed = false
        effect.level = NSWindow.Level(rawValue: friend.level.rawValue + 1)
        updateMotion()
    }

    func updateMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        petView.updateMotion()
    }

    static func loadEffects(from url: URL?) -> [CGImage] {
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sprite = CGImageSourceCreateImageAtIndex(source, 0, nil), sprite.width == sprite.height * 12 else { return [] }
        return (0..<12).compactMap { index in
            sprite.cropping(to: CGRect(x: index * sprite.height, y: 0, width: sprite.height, height: sprite.height))
        }
    }

    func show(_ moment: FriendScene.Moment, at elapsed: TimeInterval, start: TimeInterval,
              mainFrame: CGRect, display: CGRect) {
        if friend.frame.origin != moment.friend.origin { friend.setFrameOrigin(moment.friend.origin) }
        let visible = friend.frame.intersection(display)
        if visible.isEmpty {
            if friend.isVisible {
                friend.orderOut(nil)
                petView.setRunning(false)
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayMask.frame = visible.offsetBy(dx: -friend.frame.minX, dy: -friend.frame.minY)
            CATransaction.commit()
            petView.playMotionClip(moment.friend.cue.clips, facing: moment.friend.facing, start: start + moment.beat,
                                   hidden: moment.hidesPets && !frames.isEmpty)
            if !friend.isVisible {
                petView.setRunning(true)
                friend.orderFrontRegardless()
            }
        }
        guard let kind = moment.effect, frames.count == 12 else {
            if effect.isVisible { effect.orderOut(nil) }
            return
        }
        let (first, fps, loop) = switch kind {
        case .dust: (0, 12.0, true)
        case .spark: (4, 5.0, false)
        case .hearts: (8, 4.0, false)
        }
        let index = reduceMotion ? 0 : AnimationClock.frameIndex(elapsed: elapsed - moment.beat, fps: fps, count: 4, loop: loop)
        let pair = mainFrame.union(friend.frame)
        let scale = min(2.5, max(1, max(mainFrame.height, friend.frame.height) / 40))
        let size = kind == .dust
            ? CGSize(width: pair.width + 16, height: pair.height + 28)
            : CGSize(width: 30 * scale, height: 30 * scale)
        let left = mainFrame.midX < friend.frame.midX ? mainFrame : friend.frame
        let right = mainFrame.midX < friend.frame.midX ? friend.frame : mainFrame
        let center = kind == .dust ? CGPoint(x: pair.midX, y: pair.midY + 6)
            : CGPoint(x: (left.maxX + right.minX) / 2, y: kind == .hearts ? pair.maxY : max(left.midY, right.midY))
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        let frame = CGRect(origin: Placement.clampedOrigin(origin, petSize: size, in: display), size: size)
        if effect.frame != frame { effect.setFrame(frame, display: false) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectView.layer?.contents = frames[first + index]
        CATransaction.commit()
        if !effect.isVisible { effect.orderFrontRegardless() }
    }

    func close() {
        petView.setRunning(false)
        friend.close()
        effect.close()
    }
}
