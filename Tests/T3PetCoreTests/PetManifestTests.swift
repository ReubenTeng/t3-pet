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
        #expect(manifest.wander == nil && manifest.stunts == nil)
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

    @Test func readsMotionOptionsAndExtraStates() throws {
        let library = PetLibrary(builtInDir: motionFixtures, userDir: motionFixtures.appendingPathComponent("absent"))
        let loaded = library.reload()
        let pet = try #require(loaded.pets.first)
        #expect(loaded.issues.isEmpty)
        #expect(pet.manifest.wander == WanderTuning(speed: 120, pauseMin: 0.2, pauseMax: 0.8))
        #expect(pet.manifest.stunts == ["kick", "missing", "backflip", "kick", "idle"])
        #expect(pet.stuntNames == ["kick", "backflip"])
        #expect(pet.exactClip(named: "kick")?.1.travel == 200)
        #expect(pet.exactClip(named: "backflip")?.1.travel == nil)
        #expect(pet.exactClip(named: "custom")?.1.frames == .inline(["extra"]))
        #expect(pet.exactClip(named: "dance") != nil && pet.exactClip(named: "fight") != nil)
        #expect(pet.exactClip(named: "missing") == nil)
    }

    @Test func clampsWanderOptionsAndUsesDefaultsForOmittedFields() throws {
        func decode(_ json: String) throws -> WanderTuning {
            try JSONDecoder().decode(WanderTuning.self, from: Data(json.utf8))
        }
        let high = try decode(#"{"speed": 999, "pauseMin": 60, "pauseMax": -2}"#)
        #expect(high.speed == 300 && high.pauseMin == 30 && high.pauseMax == 30)
        let low = try decode(#"{"speed": -5, "pauseMin": -2, "pauseMax": 100}"#)
        #expect(low.speed == 10 && low.pauseMin == 0 && low.pauseMax == 30)
        let partial = try decode(#"{"pauseMin": 5}"#)
        #expect(partial.speed == 40 && partial.pauseMin == 5 && partial.pauseMax == 5)
        #expect(partial.speed(atSizeScale: 2) == 80)
        #expect(high.speed(atSizeScale: 2) == 300)
    }

    @Test func ignoresMalformedExtraStatesWhileRejectingBrokenStandardStates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("t3pet-manifest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func writePet(folder: String, json: String) throws -> URL {
            let dir = root.appendingPathComponent(folder)
            let petDir = dir.appendingPathComponent("pet")
            try FileManager.default.createDirectory(at: petDir, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: petDir.appendingPathComponent("pet.json"))
            return dir
        }

        let extraBrokenDir = try writePet(folder: "extra-broken", json: """
        {
          "id": "extra-broken", "name": "Extra Broken", "kind": "ascii",
          "stunts": ["bad_stunt", "missing_stunt"],
          "states": {
            "idle":          { "frames": ["(o.o)"], "fps": 4, "loop": true },
            "fight":         { "frames": ["(>_<)"], "fps": 0, "loop": true },
            "dance":         { "frames": "missing.txt", "fps": 6, "loop": true },
            "bad_stunt":     { "frames": ["(^-^)"], "fps": -2, "loop": false },
            "missing_stunt": { "frames": "absent.txt", "fps": 6, "loop": false }
          }
        }
        """)
        let extraLoaded = PetLibrary(builtInDir: extraBrokenDir, userDir: root.appendingPathComponent("absent")).reload()
        #expect(extraLoaded.issues.isEmpty)
        let extraPet = try #require(extraLoaded.pets.first)
        #expect(extraPet.exactClip(named: "fight") == nil)
        #expect(extraPet.exactClip(named: "dance") == nil)
        #expect(extraPet.exactClip(named: "bad_stunt") == nil)
        #expect(extraPet.exactClip(named: "missing_stunt") == nil)
        #expect(extraPet.stuntNames.isEmpty)

        let badFpsStandard = try writePet(folder: "bad-standard-fps", json: """
        {
          "id": "bad-fps", "name": "Bad FPS", "kind": "ascii",
          "states": {
            "idle":    { "frames": ["(o.o)"], "fps": 4, "loop": true },
            "running": { "frames": ["(o_o)"], "fps": 0, "loop": true }
          }
        }
        """)
        let fpsLoaded = PetLibrary(builtInDir: badFpsStandard, userDir: root.appendingPathComponent("absent")).reload()
        #expect(fpsLoaded.pets.isEmpty && fpsLoaded.issues.count == 1)

        let missingStandard = try writePet(folder: "missing-standard-file", json: """
        {
          "id": "missing-walk", "name": "Missing Walk", "kind": "ascii",
          "states": {
            "idle": { "frames": ["(o.o)"], "fps": 4, "loop": true },
            "walk": { "frames": "missing.txt", "fps": 8, "loop": true }
          }
        }
        """)
        let walkLoaded = PetLibrary(builtInDir: missingStandard, userDir: root.appendingPathComponent("absent")).reload()
        #expect(walkLoaded.pets.isEmpty && walkLoaded.issues.count == 1)
    }
}

let motionFixtures = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/motion-pets")
