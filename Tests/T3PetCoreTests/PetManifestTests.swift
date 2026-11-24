import Foundation
import Testing
@testable import T3PetCore

struct PetManifestTests {
    @Test func decodesSpriteExample() throws {
        let example = Data("""
        {
          "id": "byte-cat", "name": "Byte the Cat", "kind": "sprite", "size": [64, 64], "scale": 2,
          "states": {
            "idle":        { "frames": "idle.png",  "count": 4, "fps": 4,  "loop": true },
            "running":     { "frames": "run.png",   "count": 6, "fps": 12, "loop": true },
            "needs_input": { "frames": "wave.png",  "count": 4, "fps": 8,  "loop": true },
            "ready":       { "frames": "happy.png", "count": 6, "fps": 10, "loop": true },
            "blocked":     { "frames": "sad.png",   "count": 2, "fps": 2,  "loop": true },
            "warning":     { "frames": "sweat.png", "count": 2, "fps": 4,  "loop": true }
          }
        }
        """.utf8)
        let manifest = try JSONDecoder().decode(PetManifest.self, from: example)
        #expect(manifest.id == "byte-cat" && manifest.kind == .sprite)
        #expect(manifest.size == [64, 64] && manifest.scale == 2)
        #expect(manifest.states["idle"]?.frames == .file("idle.png"))
        #expect(manifest.states["running"]?.fps == 12)
        #expect(manifest.states.count == 6)
    }

    @Test func decodesInlineFrames() throws {
        let url = petFixtures.appendingPathComponent("good-ascii/pet.json")
        let manifest = try JSONDecoder().decode(PetManifest.self, from: Data(contentsOf: url))
        #expect(manifest.states["running"]?.frames == .inline(["run", "run!"]))
    }

    @Test func fallsBackToTheCorrectClip() throws {
        let library = PetLibrary(builtInDir: petFixtures, userDir: petFixtures.appendingPathComponent("absent"))
        let pet = try #require(library.reload().pets.first { $0.manifest.kind == .ascii })
        #expect(pet.clip(for: .warning, current: .running).1.frames == pet.clip(for: .running).1.frames)
        #expect(pet.clip(for: .needs_input).1.frames == pet.clip(for: .running).1.frames)
        for state in [PetClipKey.ready, .blocked, .sleeping] {
            #expect(pet.clip(for: state).1.frames == pet.clip(for: .idle).1.frames)
        }
        #expect(PetClipKey.for(.needsInput) == .needs_input)
    }

    @Test func parsesASCIIFile() throws {
        let library = PetLibrary(builtInDir: petFixtures, userDir: petFixtures.appendingPathComponent("absent"))
        let pet = try #require(library.reload().pets.first { $0.manifest.kind == .ascii })
        guard case let .ascii(frames) = pet.clip(for: .idle).0 else { Issue.record("Expected ASCII frames"); return }
        #expect(frames == ["(o.o)", "(-.-)"])
    }
}
