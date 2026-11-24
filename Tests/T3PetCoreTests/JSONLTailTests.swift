import Foundation
import Testing
@testable import T3PetCore

func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

func append(_ text: String, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
}

struct JSONLTailTests {
    @Test func keepsPartialLinesAndRestartsTruncatedFiles() throws {
        try withTemporaryDirectory { folder in
            let file = folder.appendingPathComponent("fixture.jsonl")
            try Data("a\nb\nc".utf8).write(to: file)
            let first = try JSONLTail.readNewLines(url: file, state: nil)
            #expect(first.lines == [Data("a".utf8), Data("b".utf8)])
            #expect(first.newState.offset == 4)
            try append("d\n", to: file)
            let second = try JSONLTail.readNewLines(url: file, state: first.newState)
            #expect(second.lines == [Data("cd".utf8)])
            try Data("x\n".utf8).write(to: file)
            let third = try JSONLTail.readNewLines(url: file, state: second.newState)
            #expect(third.lines == [Data("x".utf8)])
            #expect(third.newState.inode == second.newState.inode)
        }
    }

    @Test func restartsWhenInodeChanges() throws {
        try withTemporaryDirectory { folder in
            let file = folder.appendingPathComponent("fixture.jsonl")
            try Data("x\n".utf8).write(to: file)
            let first = try JSONLTail.readNewLines(url: file, state: nil)
            try Data("new\n".utf8).write(to: file, options: .atomic)
            let second = try JSONLTail.readNewLines(url: file, state: first.newState)
            #expect(second.newState.inode != first.newState.inode)
            #expect(second.lines == [Data("new".utf8)])
        }
    }
}
