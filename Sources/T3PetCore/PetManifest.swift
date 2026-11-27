import Foundation

public struct WanderTuning: Decodable, Equatable, Sendable {
    public let speed: Double
    public let pauseMin: Double
    public let pauseMax: Double
    private let usesDefaultSpeed: Bool

    public init(speed: Double? = nil, pauseMin: Double = 0.5, pauseMax: Double = 2) {
        usesDefaultSpeed = speed == nil
        self.speed = min(300, max(10, speed ?? 40))
        self.pauseMin = min(30, max(0, pauseMin))
        self.pauseMax = min(30, max(self.pauseMin, pauseMax))
    }

    public func speed(atSizeScale scale: CGFloat) -> Double {
        usesDefaultSpeed ? speed * scale : speed
    }

    private enum CodingKeys: String, CodingKey { case speed, pauseMin, pauseMax }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(speed: try values.decodeIfPresent(Double.self, forKey: .speed),
                  pauseMin: try values.decodeIfPresent(Double.self, forKey: .pauseMin) ?? 0.5,
                  pauseMax: try values.decodeIfPresent(Double.self, forKey: .pauseMax) ?? 2)
    }
}

public enum PetClipKey: String, CaseIterable, Sendable {
    case idle, running, needs_input, ready, blocked, warning, sleeping, enter, walk

    public static func `for`(_ state: ThreadState) -> PetClipKey {
        switch state {
        case .idle: .idle
        case .running: .running
        case .needsInput: .needs_input
        case .ready: .ready
        case .blocked: .blocked
        case .sleeping: .sleeping
        }
    }
}

public struct PetManifest: Decodable, Sendable {
    public enum Kind: String, Decodable, Sendable { case sprite, ascii }

    public let id, name: String
    public let kind: Kind
    public let size: [Int]?
    public let scale: Int?
    public let color: String?
    public let states: [String: ClipSpec]
    public let wander: WanderTuning?
    public let stunts: [String]?
}

public struct ClipSpec: Decodable, Sendable {
    public enum FramesSource: Decodable, Equatable, Sendable {
        case file(String), inline([String])

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let filename = try? container.decode(String.self) {
                self = .file(filename)
            } else {
                self = .inline(try container.decode([String].self))
            }
        }
    }

    public let frames: FramesSource
    public let count: Int?
    public let fps: Double
    public let loop: Bool
    public let color: String?
    public let travel: Double?
}

public enum PetFrames: Sendable {
    case sprite(sheet: URL, frameSize: CGSize, count: Int)
    case ascii([String])

    public var count: Int {
        switch self {
        case let .sprite(_, _, count): count
        case let .ascii(frames): frames.count
        }
    }
}

public struct Pet: Sendable {
    public let manifest: PetManifest
    public let folder: URL
    public let stuntNames: [String]
    private let clips: [String: (PetFrames, ClipSpec)]
    private let idle: (PetFrames, ClipSpec)

    init(manifest: PetManifest, folder: URL, clips: [String: (PetFrames, ClipSpec)], idle: (PetFrames, ClipSpec),
         stuntNames: [String]) {
        self.manifest = manifest
        self.folder = folder
        self.clips = clips
        self.idle = idle
        self.stuntNames = stuntNames
    }

    public func exactClip(named name: String) -> (PetFrames, ClipSpec)? {
        clips[name]
    }

    public func clip(for key: PetClipKey) -> (PetFrames, ClipSpec) {
        clip(for: key, current: .idle)
    }

    public func clip(for key: PetClipKey, current: PetClipKey) -> (PetFrames, ClipSpec) {
        if let clip = clips[key.rawValue] { return clip }
        if key == .warning && current != .warning { return clip(for: current) }
        if key == .needs_input, let running = clips[PetClipKey.running.rawValue] { return running }
        return idle
    }
}
