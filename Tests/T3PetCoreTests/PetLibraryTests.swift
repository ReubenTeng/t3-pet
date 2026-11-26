import Foundation
import Testing
@testable import T3PetCore

let petFixtures = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/pets")

struct PetLibraryTests {
    @Test func loadsValidPetsAndReportsMissingIdle() {
        let result = PetLibrary(builtInDir: petFixtures, userDir: petFixtures.appendingPathComponent("absent")).reload()
        #expect(Set(result.pets.map(\.manifest.id)) == ["ascii", "byte-cat"])
        #expect(result.issues.count == 1)
        #expect(result.issues.first?.folder.lastPathComponent == "bad-missing-idle")
        #expect(result.issues.first?.reason == "missing required state idle")
    }

    @Test func missingWalkClipUsesIdleFrames() throws {
        let result = PetLibrary(builtInDir: petFixtures, userDir: petFixtures.appendingPathComponent("absent")).reload()
        let pet = try #require(result.pets.first { $0.manifest.id == "ascii" })
        let (walk, walkSpec) = pet.clip(for: .walk)
        let (idle, idleSpec) = pet.clip(for: .idle)
        guard case let .ascii(walkFrames) = walk, case let .ascii(idleFrames) = idle else {
            Issue.record("Expected ASCII frames")
            return
        }
        #expect(walkFrames == idleFrames)
        #expect(walkSpec.fps == idleSpec.fps)
    }

    @Test func validatesDimensionsAndKind() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let wrongSize = folder.appendingPathComponent("wrong-size")
        let wrongKind = folder.appendingPathComponent("wrong-kind")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: petFixtures.appendingPathComponent("good-sprite"), to: wrongSize)
        try FileManager.default.copyItem(at: petFixtures.appendingPathComponent("good-ascii"), to: wrongKind)
        let sprite = wrongSize.appendingPathComponent("pet.json")
        let ascii = wrongKind.appendingPathComponent("pet.json")
        try String(contentsOf: sprite, encoding: .utf8).replacingOccurrences(of: "[32, 32]", with: "[16, 32]")
            .write(to: sprite, atomically: true, encoding: .utf8)
        try String(contentsOf: ascii, encoding: .utf8).replacingOccurrences(of: "\"kind\": \"ascii\"", with: "\"kind\": \"video\"")
            .write(to: ascii, atomically: true, encoding: .utf8)
        let result = PetLibrary(builtInDir: folder, userDir: folder.appendingPathComponent("absent")).reload()
        #expect(result.pets.isEmpty)
        let width = try #require(result.issues.first { $0.folder.lastPathComponent == "wrong-size" }?.reason)
        #expect(width.contains("idle.png") && width.contains("128") && width.contains("64"))
        #expect(result.issues.first { $0.folder.lastPathComponent == "wrong-kind" }?.reason.contains("video") == true)
    }

    @Test func userPetOverridesBuiltIn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let user = folder.appendingPathComponent("user-pet")
        try FileManager.default.copyItem(at: petFixtures.appendingPathComponent("good-ascii"), to: user)
        try FileManager.default.copyItem(at: petFixtures.appendingPathComponent("bad-missing-idle"),
                                         to: folder.appendingPathComponent("bad-user-pet"))
        let result = PetLibrary(builtInDir: petFixtures, userDir: folder).reload()
        #expect(result.pets.filter { $0.manifest.id == "ascii" }.map { $0.folder.lastPathComponent } == ["user-pet"])
        #expect(result.issues.contains { $0.folder.lastPathComponent == "bad-user-pet" })
        #expect(!result.pets.contains { $0.manifest.id == "missing" })
    }

    @Test func shippedArtLoadsWithoutIssues() {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let builtIn = root.appendingPathComponent("Sources/T3Pet/Resources/Pets")
        let result = PetLibrary(builtInDir: builtIn, userDir: builtIn.appendingPathComponent("absent")).reload()
        #expect(result.issues.isEmpty, "\(result.issues)")
        let sports = Set(["dunk", "kick", "ace", "shred"])
        #expect(Set(result.pets.map(\.manifest.id)) == sports.union(["byte", "blob", "tee"]))
        let expectedStates = Set(PetClipKey.allCases.filter { $0 != .enter && $0 != .walk }.map(\.rawValue))
        for pet in result.pets where sports.contains(pet.manifest.id) {
            #expect(pet.manifest.kind == .sprite)
            #expect(pet.manifest.size == [32, 32])
            #expect(pet.manifest.scale == 2)
            #expect(Set(pet.manifest.states.keys).subtracting([PetClipKey.walk.rawValue]) == expectedStates)
            for clip in pet.manifest.states.values {
                #expect(clip.loop)
            }
        }
    }
}
