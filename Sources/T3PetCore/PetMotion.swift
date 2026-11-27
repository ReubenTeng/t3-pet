import Foundation

public struct MotionEligibility: Sendable {
    public var state: ThreadState
    public var wandering: Bool
    public var visits: Bool
    public var visible: Bool
    public var interacting: Bool
    public var trackingMenu: Bool
    public var warning: Bool
    public var fullScreen: Bool
    public var sameDisplay: Bool
    public var runningClip: Bool

    public init(state: ThreadState, wandering: Bool = true, visits: Bool = true, visible: Bool = true,
                interacting: Bool = false, warning: Bool = false, fullScreen: Bool = false,
                sameDisplay: Bool = true, runningClip: Bool = true, trackingMenu: Bool = false) {
        self.state = state
        self.wandering = wandering
        self.visits = visits
        self.visible = visible
        self.interacting = interacting
        self.trackingMenu = trackingMenu
        self.warning = warning
        self.fullScreen = fullScreen
        self.sameDisplay = sameDisplay
        self.runningClip = runningClip
    }

    private var baseBlock: String? {
        if !visible { return "pet is hidden" }
        if interacting { return "pet interaction or tray is active" }
        if fullScreen { return "front window is full screen" }
        if !sameDisplay { return "pet changed displays" }
        return nil
    }

    package var wanderBlock: String? {
        if !wandering { return "Wander is off" }
        if let baseBlock { return baseBlock }
        if trackingMenu { return "pet menu is open" }
        if warning { return "limit warning is active" }
        if state != .running { return "pet state is \(state)" }
        return runningClip ? nil : "running clip is not active"
    }

    package func visitBlock(manual: Bool = false, continuing: Bool = false) -> String? {
        if let baseBlock { return baseBlock }
        if state == .needsInput { return "pet needs input" }
        if trackingMenu && (!manual || !continuing) { return "pet menu is open" }
        if manual { return nil }
        if warning { return "limit warning is active" }
        if !wandering { return "Wander is off" }
        if !visits { return "Friend Visits is off" }
        return wanderBlock
    }

    public var allowsWander: Bool { wanderBlock == nil }

    public func allowsVisit(manual: Bool = false) -> Bool {
        visitBlock(manual: manual) == nil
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

    public func isStuntDue(at time: TimeInterval) -> Bool {
        stuntAt.map { time >= $0 } ?? false
    }

    public func isVisitDue(at time: TimeInterval) -> Bool {
        visitAt.map { time >= $0 } ?? false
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

    public mutating func deferVisit(from time: TimeInterval, using random: inout some RandomNumberGenerator) {
        visitAt = time + Double.random(in: 10...20, using: &random)
    }

    package mutating func retryObstructedVisit(at time: TimeInterval, wasVisiting: Bool,
                                               using random: inout some RandomNumberGenerator) {
        if wasVisiting || isVisitDue(at: time) { deferVisit(from: time, using: &random) }
    }

    public func nextDeadline(nextTrip: TimeInterval, holdUntil: TimeInterval, dragPause: TimeInterval) -> TimeInterval {
        max(holdUntil, dragPause, min(nextTrip, stuntAt ?? .infinity, visitAt ?? .infinity))
    }

    public static func canStartTrip(at time: TimeInterval, nextTrip: TimeInterval,
                                    holdUntil: TimeInterval, dragPause: TimeInterval) -> Bool {
        time >= max(nextTrip, holdUntil, dragPause)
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
        let epsilon: CGFloat = 1
        guard bounds.width >= frame.width, bounds.height >= frame.height,
              frame.minY >= bounds.minY - epsilon, frame.maxY <= bounds.maxY + epsilon,
              !windows.contains(where: { overlaps($0, frame) }) else { return frame.origin }
        let lower = min(bounds.minX, frame.minX)
        let upper = max(bounds.maxX - frame.width, frame.minX)
        var limit = min(upper, max(lower, proposedX))
        for window in windows where !window.isEmpty && window.minY < frame.maxY && window.maxY > frame.minY {
            if limit > frame.minX, window.minX >= frame.maxX { limit = min(limit, window.minX - frame.width) }
            if limit < frame.minX, window.maxX <= frame.minX { limit = max(limit, window.maxX) }
        }
        return CGPoint(x: limit, y: frame.minY)
    }

    public static func isClear(from frame: CGRect, to target: CGPoint, windows: [CGRect]) -> Bool {
        !windows.contains { window in
            guard !window.isEmpty,
                  let horizontal = overlapTimes(from: frame.minX, to: target.x,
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
