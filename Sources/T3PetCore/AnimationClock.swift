import Foundation

public struct AnimationClock {
    public static func frameIndex(elapsed: TimeInterval, fps: Double, count: Int, loop: Bool) -> Int {
        guard count > 1, elapsed > 0, fps > 0, fps.isFinite else { return 0 }
        let index = (elapsed * fps).rounded(.down)
        if !loop && index >= Double(count - 1) { return count - 1 }
        guard index.isFinite else { return 0 }
        let frame = loop ? index.truncatingRemainder(dividingBy: Double(count)) : index
        return Int(exactly: frame) ?? count - 1
    }
}
