import AppKit
import ImageIO
import T3PetCore

private final class FriendOverlayPanel: PetOverlayPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class FriendPanels {
    let petView: PetView
    private let friend: PetOverlayPanel
    private let friendContainer = NSView()
    private let effect = FriendOverlayPanel(size: CGSize(width: 1, height: 1))
    private let effectView = NSView()
    private let frames: [CGImage]
    private let friendSize: CGSize
    private var reduceMotion = false

    private(set) var frame: CGRect

    init(pet: Pet, size: CGSize, frames: [CGImage]) {
        self.frames = frames
        friendSize = size
        frame = CGRect(origin: .zero, size: size)
        friend = FriendOverlayPanel(size: CGSize(width: 1, height: 1))
        friendContainer.wantsLayer = true
        friendContainer.clipsToBounds = true
        friendContainer.layer?.masksToBounds = true
        petView = PetView(frame: CGRect(origin: .zero, size: size), allowsIdleSleep: false)
        petView.autoresizingMask = []
        petView.setPet(pet)
        friendContainer.addSubview(petView)
        friend.contentView = friendContainer
        friend.minSize = CGSize(width: 1, height: 1)
        friend.ignoresMouseEvents = true
        friend.isReleasedWhenClosed = false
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
        frame = CGRect(origin: moment.friend.origin, size: friendSize)
        if let clipped = Placement.clipped(frame: frame, in: display) {
            if friend.frame != clipped.panel { friend.setFrame(clipped.panel, display: false) }
            let actual = friend.frame
            let contentFrame = CGRect(x: frame.minX - actual.minX, y: frame.minY - actual.minY,
                                      width: frame.width, height: frame.height)
            if petView.frame != contentFrame { petView.frame = contentFrame }
            petView.playMotionClip(moment.friend.cue.clips, facing: moment.friend.facing, start: start + moment.beat,
                                   hidden: moment.hidesPets && !frames.isEmpty)
            if !friend.isVisible {
                petView.setRunning(true)
                friend.orderFrontRegardless()
            }
        } else if friend.isVisible {
            friend.orderOut(nil)
            petView.setRunning(false)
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
        let pair = mainFrame.union(frame)
        let scale = min(2.5, max(1, max(mainFrame.height, frame.height) / 40))
        let size = kind == .dust
            ? CGSize(width: pair.width + 16, height: pair.height + 28)
            : CGSize(width: 30 * scale, height: 30 * scale)
        let left = mainFrame.midX < frame.midX ? mainFrame : frame
        let right = mainFrame.midX < frame.midX ? frame : mainFrame
        let center = kind == .dust ? CGPoint(x: pair.midX, y: pair.midY + 6)
            : CGPoint(x: (left.maxX + right.minX) / 2, y: kind == .hearts ? pair.maxY : max(left.midY, right.midY))
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        let effectFrame = CGRect(origin: Placement.clampedOrigin(origin, petSize: size, in: display), size: size)
        if effect.frame != effectFrame { effect.setFrame(effectFrame, display: false) }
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
