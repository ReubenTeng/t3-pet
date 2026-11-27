import Foundation

public struct MotionEligibility: Sendable {
    public var state: ThreadState
    public var wandering: Bool
    public var visits: Bool
    public var visible: Bool
    public var interacting: Bool
    public var warning: Bool
    public var fullScreen: Bool
    public var sameDisplay: Bool
    public var runningClip: Bool

    public init(state: ThreadState, wandering: Bool = true, visits: Bool = true, visible: Bool = true,
                interacting: Bool = false, warning: Bool = false, fullScreen: Bool = false,
                sameDisplay: Bool = true, runningClip: Bool = true) {
        self.state = state
        self.wandering = wandering
        self.visits = visits
        self.visible = visible
        self.interacting = interacting
        self.warning = warning
        self.fullScreen = fullScreen
        self.sameDisplay = sameDisplay
        self.runningClip = runningClip
    }

    private var motionBlock: String? {
        if !wandering { return "Wander is off" }
        if !visible { return "pet is hidden" }
        if interacting { return "pet interaction or tray is active" }
        if warning { return "limit warning is active" }
        if fullScreen { return "front window is full screen" }
        if !sameDisplay { return "pet changed displays" }
        return nil
    }

    package var wanderBlock: String? {
        if let motionBlock { return motionBlock }
        if state != .running { return "pet state is \(state)" }
        return runningClip ? nil : "running clip is not active"
    }

    package func visitBlock(debugState: ThreadState? = nil) -> String? {
        if let motionBlock { return motionBlock }
        if !visits { return "Friend Visits is off" }
        if let debugState { return state == debugState ? nil : "pet state changed" }
        return wanderBlock
    }

    public var allowsWander: Bool { wanderBlock == nil }

    public func allowsVisit(debugState: ThreadState? = nil) -> Bool {
        visitBlock(debugState: debugState) == nil
    }
}

public struct MotionSchedule: Sendable {
    public private(set) var stuntAt: TimeInterval?
    public private(set) var visitAt: TimeInterval?
    private var lastStunts: [String: String] = [:]

    public init() {}

    public mutating func arm(at time: TimeInterval, hasStunts: Bool, hasFriends: Bool,
                             using random: inout some RandomNumberGenerator) {
        if !hasStunts { stuntAt = nil }
        else if stuntAt == nil { stuntAt = time + Double.random(in: 20...40, using: &random) }
        if !hasFriends { visitAt = nil }
        else if visitAt == nil { visitAt = time + Double.random(in: 180...300, using: &random) }
    }

    public mutating func takeStunt(at time: TimeInterval, petID: String, names: [String],
                                   using random: inout some RandomNumberGenerator) -> String? {
        guard let stuntAt, time >= stuntAt else { return nil }
        self.stuntAt = nil
        let choices = names.count > 1 ? names.filter { $0 != lastStunts[petID] } : names
        guard let name = choices.randomElement(using: &random) else { return nil }
        lastStunts[petID] = name
        return name
    }

    public mutating func takeVisit(at time: TimeInterval) -> Bool {
        guard let visitAt, time >= visitAt else { return false }
        self.visitAt = nil
        return true
    }

    public mutating func disarm() {
        stuntAt = nil
        visitAt = nil
    }

    public static func friend(in pets: [Pet], excluding currentID: String,
                              using random: inout some RandomNumberGenerator) -> Pet? {
        pets.filter { $0.manifest.id != currentID }.randomElement(using: &random)
    }
}

public struct StuntPlan: Sendable {
    public let duration: TimeInterval
    private let startX: CGFloat
    private var velocity: Double

    public init(frames: PetFrames, spec: ClipSpec, startX: CGFloat, facing: WanderPlanner.Facing) {
        duration = Double(frames.count) / spec.fps
        self.startX = startX
        velocity = max(0, spec.travel ?? 0) * (facing == .right ? 1 : -1)
    }

    public mutating func step(at elapsed: TimeInterval, from frame: CGRect, in bounds: CGRect,
                              windows: [CGRect]) -> (origin: CGPoint, finished: Bool) {
        let time = min(duration, max(0, elapsed))
        let proposedX = velocity == 0 ? frame.minX : startX + velocity * time
        let origin = MotionPath.horizontal(from: frame, toward: proposedX, in: bounds, windows: windows)
        if origin.x != proposedX { velocity = 0 }
        return (origin, elapsed >= duration)
    }
}

public enum MotionPath {
    public static func horizontal(from frame: CGRect, toward proposedX: CGFloat, in bounds: CGRect,
                                  windows: [CGRect]) -> CGPoint {
        guard bounds.contains(frame), !windows.contains(where: { overlaps($0, frame) }) else { return frame.origin }
        var limit = min(bounds.maxX - frame.width, max(bounds.minX, proposedX))
        for window in windows where window.minY < frame.maxY && window.maxY > frame.minY {
            if limit > frame.minX, window.minX >= frame.maxX { limit = min(limit, window.minX - frame.width) }
            if limit < frame.minX, window.maxX <= frame.minX { limit = max(limit, window.maxX) }
        }
        return CGPoint(x: limit, y: frame.minY)
    }

    public static func isClear(from frame: CGRect, to target: CGPoint, windows: [CGRect]) -> Bool {
        !windows.contains { window in
            guard let horizontal = overlapTimes(from: frame.minX, to: target.x,
                                                low: window.minX - frame.width, high: window.maxX),
                  let vertical = overlapTimes(from: frame.minY, to: target.y,
                                              low: window.minY - frame.height, high: window.maxY) else { return false }
            return max(0, horizontal.lowerBound, vertical.lowerBound) < min(1, horizontal.upperBound, vertical.upperBound)
        }
    }

    private static func overlaps(_ first: CGRect, _ second: CGRect) -> Bool {
        !first.intersection(second).isEmpty
    }

    private static func overlapTimes(from start: CGFloat, to end: CGFloat, low: CGFloat, high: CGFloat) -> ClosedRange<CGFloat>? {
        let distance = end - start
        if distance == 0 { return low < start && start < high ? -.infinity ... .infinity : nil }
        let first = (low - start) / distance
        let second = (high - start) / distance
        return min(first, second)...max(first, second)
    }
}
