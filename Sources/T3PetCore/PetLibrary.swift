import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PetLoadIssue: Sendable {
    public let folder: URL
    public let reason: String
}

public final class PetLibrary: Sendable {
    private struct InvalidPet: Error { let reason: String }

    private let builtInDir: URL
    private let userDir: URL

    public init(builtInDir: URL, userDir: URL) {
        self.builtInDir = builtInDir
        self.userDir = userDir
    }

    public func reload() -> (pets: [Pet], issues: [PetLoadIssue]) {
        var pets: [String: Pet] = [:]
        var issues: [PetLoadIssue] = []
        for root in [builtInDir, userDir] {
            let folders = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )) ?? []
            for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                do {
                    let pet = try load(folder)
                    pets[pet.manifest.id] = pet
                } catch {
                    let reason = (error as? InvalidPet)?.reason ?? String(describing: error)
                    issues.append(PetLoadIssue(folder: folder, reason: reason))
                }
            }
        }
        return (pets.values.sorted(by: { $0.manifest.id < $1.manifest.id }), issues)
    }

    private func load(_ folder: URL) throws -> Pet {
        let manifestURL = try asset("pet.json", in: folder)
        let manifest = try JSONDecoder().decode(PetManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.states["idle"] != nil else { throw InvalidPet(reason: "missing required state idle") }
        guard (manifest.scale ?? 1) > 0 else { throw InvalidPet(reason: "scale must be positive") }
        if let size = manifest.size, (size.count != 2 || size.contains(where: { $0 <= 0 })) {
            throw InvalidPet(reason: "size must have two positive dimensions")
        }
        var clips: [String: (PetFrames, ClipSpec)] = [:]
        for (name, spec) in manifest.states {
            do {
                guard spec.fps.isFinite && spec.fps > 0 else { throw InvalidPet(reason: "\(name): fps must be positive") }
                let frames = switch manifest.kind {
                case .sprite: try loadSprite(spec, size: manifest.size, folder: folder)
                case .ascii: try loadASCII(spec, state: name, folder: folder)
                }
                clips[name] = (frames, spec)
            } catch {
                if PetClipKey(rawValue: name) != nil { throw error }
                NSLog("T3 Pet: Ignored state %@ in %@", name, manifest.id)
            }
        }
        guard let idle = clips[PetClipKey.idle.rawValue] else { throw InvalidPet(reason: "missing required state idle") }
        return Pet(manifest: manifest, folder: folder, clips: clips, idle: idle, stuntNames: validStunts(manifest, clips: clips))
    }

    private func validStunts(_ manifest: PetManifest, clips: [String: (PetFrames, ClipSpec)]) -> [String] {
        var seen: Set<String> = []
        return (manifest.stunts ?? []).filter { name in
            guard seen.insert(name).inserted else { return false }
            guard let (frames, spec) = clips[name], !spec.loop, (Double(frames.count) / spec.fps).isFinite else {
                NSLog("T3 Pet: Ignored stunt %@ in %@: no valid one-shot clip", name, manifest.id)
                return false
            }
            return true
        }
    }

    private func loadSprite(_ spec: ClipSpec, size: [Int]?, folder: URL) throws -> PetFrames {
        guard case let .file(filename) = spec.frames, let size, let count = spec.count, count > 0 else {
            throw InvalidPet(reason: "sprite clips need a PNG file, size and positive count")
        }
        let url = try asset(filename, in: folder)
        let (expectedWidth, overflow) = size[0].multipliedReportingOverflow(by: count)
        guard !overflow else { throw InvalidPet(reason: "\(filename): frame width times count is too large") }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int else {
            throw InvalidPet(reason: "\(filename): cannot read PNG dimensions")
        }
        guard width == expectedWidth && height == size[1] else {
            throw InvalidPet(reason: "\(filename): dimensions \(width)×\(height), expected \(expectedWidth)×\(size[1])")
        }
        return .sprite(sheet: url, frameSize: CGSize(width: size[0], height: size[1]), count: count)
    }

    private func loadASCII(_ spec: ClipSpec, state: String, folder: URL) throws -> PetFrames {
        let frames: [String]
        switch spec.frames {
        case let .inline(values): frames = values
        case let .file(filename):
            let text = try String(contentsOf: asset(filename, in: folder), encoding: .utf8)
            var groups: [String] = []
            var frame: [String] = []
            for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
                if line == "---" {
                    groups.append(frame.joined(separator: "\n"))
                    frame.removeAll(keepingCapacity: true)
                } else {
                    frame.append(line)
                }
            }
            if frame.last == "" { frame.removeLast() }
            groups.append(frame.joined(separator: "\n"))
            frames = groups
        }
        guard !frames.isEmpty, frames.allSatisfy({ !$0.isEmpty }), (spec.count ?? frames.count) == frames.count else {
            throw InvalidPet(reason: "\(state): missing ASCII frames or mismatched frame count")
        }
        return .ascii(frames)
    }

    private func asset(_ name: String, in folder: URL) throws -> URL {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        let url = root.appendingPathComponent(name).resolvingSymlinksInPath().standardizedFileURL
        guard !name.hasPrefix("/"), url.path.hasPrefix(root.path + "/"),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw InvalidPet(reason: "\(name): not a file inside the pet folder")
        }
        return url
    }
}
