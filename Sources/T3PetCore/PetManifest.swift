import Foundation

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
}

public enum PetFrames: Sendable {
    case sprite(sheet: URL, frameSize: CGSize, count: Int)
    case ascii([String])
}

public struct Pet: Sendable {
    public let manifest: PetManifest
    public let folder: URL
    private let clips: [PetClipKey: (PetFrames, ClipSpec)]
    private let idle: (PetFrames, ClipSpec)

    init(manifest: PetManifest, folder: URL, clips: [PetClipKey: (PetFrames, ClipSpec)], idle: (PetFrames, ClipSpec)) {
        self.manifest = manifest
        self.folder = folder
        self.clips = clips
        self.idle = idle
    }

    public func clip(for key: PetClipKey) -> (PetFrames, ClipSpec) {
        clip(for: key, current: .idle)
    }

    public func clip(for key: PetClipKey, current: PetClipKey) -> (PetFrames, ClipSpec) {
        if let clip = clips[key] { return clip }
        if key == .warning && current != .warning { return clip(for: current) }
        if key == .needs_input, let running = clips[.running] { return running }
        return idle
    }
}
