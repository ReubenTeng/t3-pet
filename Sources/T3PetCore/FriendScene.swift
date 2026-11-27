import Foundation

public enum FriendScene: CaseIterable, Sendable {
    case chase, fight, dance, highFive

    public static func parse(_ name: String) -> FriendScene? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "chase": .chase
        case "fight": .fight
        case "dance", "dance-off", "danceoff": .dance
        case "highfive", "high-five": .highFive
        default: nil
        }
    }

    public enum Cue: Equatable, Sendable {
        case idle, walk, ready, blocked, wave, fight, dance

        public var clips: [String] {
            switch self {
            case .idle: ["idle"]
            case .walk: ["walk", "idle"]
            case .ready: ["ready", "idle"]
            case .blocked: ["blocked", "idle"]
            case .wave: ["needs_input", "running", "idle"]
            case .fight: ["fight", "walk", "idle"]
            case .dance: ["dance", "ready", "idle"]
            }
        }
    }

    public enum Effect: Equatable, Sendable { case dust, spark, hearts }

    public struct Pose: Equatable, Sendable {
        public let origin: CGPoint
        public let cue: Cue
        public let facing: WanderPlanner.Facing
    }

    public struct Moment: Equatable, Sendable {
        public let main: Pose
        public let friend: Pose
        public let effect: Effect?
        public let beat: TimeInterval
        public let hidesPets: Bool
    }

    public struct Plan: Sendable {
        public let scene: FriendScene
        public let entryDuration: TimeInterval
        public let sceneDuration: TimeInterval = 8
        public var duration: TimeInterval { entryDuration * 2 + sceneDuration }

        private let mainStart, mainMark, friendMark, edge: CGPoint
        private let mainSize, friendSize: CGSize
        private let mainInset, friendInset: CGFloat

        fileprivate init(scene: FriendScene, mainStart: CGPoint, mainMark: CGPoint, friendMark: CGPoint,
                         edge: CGPoint, mainSize: CGSize, friendSize: CGSize, mainInset: CGFloat, friendInset: CGFloat) {
            self.scene = scene
            self.mainStart = mainStart
            self.mainMark = mainMark
            self.friendMark = friendMark
            self.edge = edge
            self.mainSize = mainSize
            self.friendSize = friendSize
            self.mainInset = mainInset
            self.friendInset = friendInset
            let distance = max(hypot(friendMark.x - edge.x, friendMark.y - edge.y),
                               hypot(mainMark.x - mainStart.x, mainMark.y - mainStart.y))
            entryDuration = min(2.5, max(0.6, distance / 200))
        }

        public func moment(at elapsed: TimeInterval) -> Moment {
            let time = elapsed - entryDuration
            let mainFacing: WanderPlanner.Facing = mainMark.x < friendMark.x ? .right : .left
            let friendFacing: WanderPlanner.Facing = mainFacing == .right ? .left : .right

            func stage(main: CGPoint? = nil, friend: CGPoint? = nil, mainCue: Cue = .idle,
                       friendCue: Cue = .idle, effect: Effect? = nil, beat: TimeInterval = 0,
                       hidesPets: Bool = false, directions: (WanderPlanner.Facing, WanderPlanner.Facing)? = nil) -> Moment {
                Moment(main: Pose(origin: origin(main ?? mainMark, size: mainSize, inset: mainInset),
                                  cue: mainCue, facing: directions?.0 ?? mainFacing),
                       friend: Pose(origin: origin(friend ?? friendMark, size: friendSize, inset: friendInset),
                                    cue: friendCue, facing: directions?.1 ?? friendFacing),
                       effect: effect, beat: entryDuration + beat, hidesPets: hidesPets)
            }

            if time < 0 {
                let main = WanderPlanner.position(from: mainStart, to: mainMark, progress: elapsed / entryDuration)
                let friend = WanderPlanner.position(from: edge, to: friendMark, progress: elapsed / entryDuration)
                return stage(main: main, friend: friend, mainCue: mainStart == mainMark ? .idle : .walk, friendCue: .walk,
                             beat: -entryDuration,
                             directions: (WanderPlanner.facing(from: mainStart, toward: mainMark, keeping: mainFacing),
                                          WanderPlanner.facing(from: edge, toward: friendMark, keeping: friendFacing)))
            }
            if time >= sceneDuration {
                let friend = WanderPlanner.position(from: friendMark, to: edge, progress: (time - sceneDuration) / entryDuration)
                return stage(friend: friend, friendCue: .walk, beat: sceneDuration,
                             directions: (mainFacing, WanderPlanner.facing(from: friendMark, toward: edge, keeping: friendFacing)))
            }

            switch scene {
            case .chase:
                if time < 6 {
                    let turns = time < 3 ? time / 3 : (6 - time) / 3
                    let step = time < 3 ? 0.001 : -0.001
                    let main = lap(turns)
                    let friend = lap(turns + 0.25)
                    return stage(main: main, friend: friend, mainCue: .walk, friendCue: .walk,
                                 directions: (WanderPlanner.facing(from: main, toward: lap(turns + step), keeping: mainFacing),
                                              WanderPlanner.facing(from: friend, toward: lap(turns + 0.25 + step), keeping: friendFacing)))
                }
                return stage(mainCue: .ready, friendCue: .ready, effect: .hearts, beat: 6)
            case .dance:
                if time < 2 { return stage(mainCue: .dance) }
                if time < 4 { return stage(friendCue: .dance, beat: 2) }
                if time < 6 { return stage(mainCue: .dance, beat: 4) }
                return stage(mainCue: .ready, friendCue: .ready, effect: .hearts, beat: 6)
            case .fight, .highFive:
                let gap = abs(friendMark.x - mainMark.x) - (mainSize.width + friendSize.width) / 2
                let step = (mainFacing == .right ? 1.0 : -1.0) * max(0, gap - 2) / 2
                let mainClose = CGPoint(x: mainMark.x + step, y: mainMark.y)
                let friendClose = CGPoint(x: friendMark.x - step, y: friendMark.y)
                if time < 1.5 {
                    return stage(main: WanderPlanner.position(from: mainMark, to: mainClose, progress: time / 1.5),
                                 friend: WanderPlanner.position(from: friendMark, to: friendClose, progress: time / 1.5),
                                 mainCue: .walk, friendCue: .walk)
                }
                if scene == .fight && time < 2.25 {
                    return stage(main: mainClose, friend: friendClose, mainCue: .fight, friendCue: .fight, beat: 1.5)
                }
                if scene == .fight && time < 4.25 {
                    return stage(main: mainClose, friend: friendClose, effect: .dust, beat: 2.25, hidesPets: true)
                }
                if scene == .highFive && time < 3.25 {
                    return stage(main: mainClose, friend: friendClose, mainCue: .wave, friendCue: .wave, beat: 1.5)
                }
                if scene == .highFive && time < 4.25 {
                    return stage(main: mainClose, friend: friendClose, mainCue: .wave, friendCue: .wave, effect: .spark, beat: 3.25)
                }
                let progress = (time - 4.25) / 0.75
                return stage(main: WanderPlanner.position(from: mainClose, to: mainMark, progress: progress),
                             friend: WanderPlanner.position(from: friendClose, to: friendMark, progress: progress),
                             mainCue: scene == .fight ? .blocked : .ready, friendCue: scene == .fight ? .blocked : .ready,
                             beat: 4.25)
            }
        }

        private func origin(_ mark: CGPoint, size: CGSize, inset: CGFloat) -> CGPoint {
            CGPoint(x: mark.x - size.width / 2, y: mark.y - inset)
        }

        private func lap(_ turns: Double) -> CGPoint {
            let height = max(mainSize.height, friendSize.height) + 12
            let route = [mainMark, friendMark, CGPoint(x: friendMark.x, y: friendMark.y + height),
                         CGPoint(x: mainMark.x, y: mainMark.y + height), mainMark]
            let index = (turns - floor(turns)) * 4
            let leg = min(3, Int(index))
            return WanderPlanner.position(from: route[leg], to: route[leg + 1], progress: index - Double(leg))
        }
    }

    public static func candidateScenes(preferred: FriendScene?,
                                       using random: inout some RandomNumberGenerator) -> [FriendScene] {
        if let preferred { return [preferred] }
        return allCases.shuffled(using: &random)
    }

    public static func plan(preferred: FriendScene? = nil, main: CGRect, friendSize: CGSize, display: CGRect,
                            visible: CGRect, pointer: CGPoint, windows: [CGRect], mainInset: CGFloat = 0,
                            friendInset: CGFloat = 0, allowOverlap: Bool = false,
                            using random: inout some RandomNumberGenerator) -> Plan? {
        let scenes = candidateScenes(preferred: preferred, using: &random)
        for scene in scenes {
            if let plan = scene.plan(main: main, friendSize: friendSize, display: display, visible: visible,
                                     pointer: pointer, windows: windows, mainInset: mainInset,
                                     friendInset: friendInset, allowOverlap: false) {
                return plan
            }
        }
        guard allowOverlap else { return nil }
        for scene in scenes {
            if let plan = scene.plan(main: main, friendSize: friendSize, display: display, visible: visible,
                                     pointer: pointer, windows: windows, mainInset: mainInset,
                                     friendInset: friendInset, allowOverlap: true) {
                return plan
            }
        }
        return nil
    }

    public func plan(main: CGRect, friendSize: CGSize, display: CGRect, visible: CGRect, pointer: CGPoint,
                     windows: [CGRect], mainInset: CGFloat = 0, friendInset: CGFloat = 0,
                     allowOverlap: Bool = false) -> Plan? {
        let width = max(main.width, friendSize.width)
        let height = max(main.height, friendSize.height)
        let space = visible.insetBy(dx: 8, dy: 8)
        let gap = width + (self == .chase ? 36 : 24)
        let loopHeight = self == .chase ? height + 12 : 0
        guard space.width >= width + gap, space.height >= height + loopHeight else { return nil }
        let start = CGPoint(x: main.midX, y: main.minY + mainInset)
        let bottom = space.minY + max(mainInset, friendInset)
        let top = space.maxY - max(main.height - mainInset, friendSize.height - friendInset) - loopHeight
        guard bottom <= top else { return nil }
        let baseline = min(top, max(bottom, start.y))
        let edges: [(distance: CGFloat, offsets: [CGFloat], offscreen: (CGPoint) -> CGPoint)] = [
            (start.x - display.minX, [-gap], { CGPoint(x: display.minX - friendSize.width / 2 - 1, y: $0.y) }),
            (display.maxX - start.x, [gap], { CGPoint(x: display.maxX + friendSize.width / 2 + 1, y: $0.y) }),
            (start.y - display.minY, [-gap, gap], { CGPoint(x: $0.x, y: display.minY - friendSize.height + friendInset - 1) }),
            (display.maxY - start.y, [-gap, gap], { CGPoint(x: $0.x, y: display.maxY + friendInset + 1) }),
        ]
        var candidates: [Plan] = []
        for edge in edges.sorted(by: { $0.distance < $1.distance }) {
            let plans = edge.offsets.map { offset in
                let low = space.minX + width / 2 - min(0, offset)
                let high = space.maxX - width / 2 - max(0, offset)
                let mainMark = CGPoint(x: min(high, max(low, start.x)), y: baseline)
                let friendMark = CGPoint(x: mainMark.x + offset, y: baseline)
                return Plan(scene: self, mainStart: start, mainMark: mainMark, friendMark: friendMark,
                            edge: edge.offscreen(friendMark), mainSize: main.size, friendSize: friendSize,
                            mainInset: mainInset, friendInset: friendInset)
            }
            let ordered = plans.sorted { first, second in
                abs(first.moment(at: first.entryDuration).main.origin.x - main.minX) + first.entryDuration
                    < abs(second.moment(at: second.entryDuration).main.origin.x - main.minX) + second.entryDuration
            }
            for plan in ordered where plan.isClear(mainSize: main.size, friendSize: friendSize, display: display,
                                                   pointer: pointer, windows: windows) {
                return plan
            }
            candidates.append(contentsOf: ordered)
        }
        guard allowOverlap else { return nil }
        if let windowClear = candidates.first(where: {
            $0.isClear(mainSize: main.size, friendSize: friendSize, display: display, pointer: nil, windows: windows)
        }) {
            return windowClear
        }
        return candidates.first
    }
}

private extension FriendScene.Plan {
    func isClear(mainSize: CGSize, friendSize: CGSize, display: CGRect, pointer: CGPoint?, windows: [CGRect]) -> Bool {
        var previous = moment(at: 0)
        let steps = Int(ceil(duration * 10))
        for index in 1...steps {
            let next = moment(at: duration * Double(index) / Double(steps))
            for (from, to, size) in [(previous.main, next.main, mainSize), (previous.friend, next.friend, friendSize)] {
                let frame = CGRect(origin: from.origin, size: size)
                let destination = CGRect(origin: to.origin, size: size)
                if let pointer {
                    guard !WanderPlanner.shouldStop(for: pointer, petRect: frame, in: display),
                          !WanderPlanner.shouldStop(for: pointer, petRect: destination, in: display) else { return false }
                }
                guard MotionPath.isClear(from: frame, to: to.origin, windows: windows) else { return false }
            }
            previous = next
        }
        return true
    }
}
