import Foundation

public enum WanderPlanner {
    public enum Facing: Equatable, Sendable { case left, right }

    public static let firstDelay: TimeInterval = 1
    public static let dropDelay: TimeInterval = 120

    public static func canWander(state: ThreadState, displaying clip: PetClipKey, warning: Bool) -> Bool {
        state == .running && clip == .running && !warning
    }

    public static func nextTarget(from origin: CGPoint, screen: CGRect, petSize: CGSize, pointer: CGPoint,
                                  frontWindows: [CGRect], scale: CGFloat = 1,
                                  using random: inout some RandomNumberGenerator) -> CGPoint? {
        let margin: CGFloat = 8
        guard screen.width >= petSize.width + margin * 2, screen.height >= petSize.height + margin * 2 else { return nil }
        let bounds = screen.insetBy(dx: margin, dy: margin)
        let maxDistance = screen.width * 0.6
        let minDistance = min(80 * scale, maxDistance / 2)
        let shortLimit = min(400, maxDistance)
        var best: (target: CGPoint, overlap: CGFloat)?
        for _ in 0..<24 {
            let angle = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            let sample = CGFloat.random(in: 0..<1, using: &random)
            let distance = sample < 0.95
                ? minDistance + (shortLimit - minDistance) * pow(sample / 0.95, 2)
                : shortLimit + (maxDistance - shortLimit) * (sample - 0.95) / 0.05
            let point = CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance)
            let target = Placement.clampedOrigin(point, petSize: petSize, in: bounds)
            let travel = hypot(target.x - origin.x, target.y - origin.y)
            let rect = CGRect(origin: target, size: petSize)
            guard travel >= minDistance, travel <= maxDistance, !isNear(pointer, rect: rect, within: 120) else { continue }
            let intersections = frontWindows.map { $0.intersection(rect) }.filter { !$0.isEmpty }
            if intersections.isEmpty { return target }
            let overlap = unionArea(intersections)
            if overlap + 0.000001 < (best?.overlap ?? .infinity) { best = (target, overlap) }
        }
        return best?.target
    }

    public static func restDuration(pointerNearby: Bool = false, tuning: WanderTuning = WanderTuning(),
                                    using random: inout some RandomNumberGenerator) -> TimeInterval {
        .random(in: pointerNearby ? 2...4 : tuning.pauseMin...tuning.pauseMax, using: &random)
    }

    public static func tripDuration(from origin: CGPoint, to target: CGPoint, scale: CGFloat,
                                    speed: Double = 40) -> TimeInterval {
        hypot(target.x - origin.x, target.y - origin.y) / (speed * scale)
    }

    public static func facing(from origin: CGPoint, toward target: CGPoint, keeping current: Facing) -> Facing {
        if target.x == origin.x { return current }
        return target.x < origin.x ? .left : .right
    }

    public static func position(from origin: CGPoint, to target: CGPoint, progress: Double) -> CGPoint {
        let time = min(1, max(0, progress))
        let ramp = 0.125
        let fraction: Double
        if time < ramp {
            fraction = time * time / (2 * ramp * (1 - ramp))
        } else if time > 1 - ramp {
            fraction = 1 - (1 - time) * (1 - time) / (2 * ramp * (1 - ramp))
        } else {
            fraction = (time - ramp / 2) / (1 - ramp)
        }
        return CGPoint(x: origin.x + (target.x - origin.x) * fraction,
                       y: origin.y + (target.y - origin.y) * fraction)
    }

    public static func shouldStop(for pointer: CGPoint, petRect: CGRect) -> Bool {
        isNear(pointer, rect: petRect, within: 80)
    }

    public static func shouldStop(for pointer: CGPoint, petRect: CGRect, in display: CGRect) -> Bool {
        let visible = petRect.intersection(display)
        return !visible.isEmpty && shouldStop(for: pointer, petRect: visible)
    }

    public static func appKitRect(from window: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: window.minX, y: primaryHeight - window.maxY, width: window.width, height: window.height)
    }

    package static func topWindowIsFullScreen(windows: [CGRect], screen: CGRect, menuBars: [CGRect]) -> Bool {
        guard let top = windows.first(where: { !$0.intersection(screen).isEmpty }) else { return false }
        return isFullScreen(frontWindows: [top], screens: [screen], menuBars: menuBars)
    }

    public static func isFullScreen(frontWindows: [CGRect], screens: [CGRect], menuBars: [CGRect] = []) -> Bool {
        screens.contains { screen in
            let coverage = screen.insetBy(dx: 2, dy: 2)
            guard !coverage.isEmpty else { return false }
            return frontWindows.contains { window in
                guard window.contains(coverage) else { return false }
                let hasMenuBarAbove = menuBars.contains { bar in
                    let overlapX = min(bar.maxX, screen.maxX) - max(bar.minX, screen.minX)
                    return overlapX >= screen.width * 0.5 && bar.minY >= window.maxY - 2 && bar.minY <= screen.maxY + 2
                }
                return !hasMenuBarAbove
            }
        }
    }

    private static func isNear(_ point: CGPoint, rect: CGRect, within distance: CGFloat) -> Bool {
        let dx = max(0, rect.minX - point.x, point.x - rect.maxX)
        let dy = max(0, rect.minY - point.y, point.y - rect.maxY)
        return hypot(dx, dy) <= distance
    }

    static func unionArea(_ rects: [CGRect]) -> CGFloat {
        let edges = Set(rects.flatMap { [$0.minX, $0.maxX] }).sorted()
        return zip(edges, edges.dropFirst()).reduce(0) { area, span in
            let (left, right) = span
            let slices = rects.filter { $0.minX < right && $0.maxX > left }.sorted { $0.minY < $1.minY }
            var top = -CGFloat.infinity
            var height: CGFloat = 0
            for slice in slices {
                height += max(0, slice.maxY - max(top, slice.minY))
                top = max(top, slice.maxY)
            }
            return area + height * (right - left)
        }
    }
}
