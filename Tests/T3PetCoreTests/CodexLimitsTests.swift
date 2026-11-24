import Foundation
import Testing
@testable import T3PetCore

struct CodexLimitsTests {
    private let now = Date(timeIntervalSince1970: 1_795_514_400)
    private let nulls = #"{"type":"event_msg","timestamp":"2026-11-24T10:00:00Z","payload":{"type":"token_count","info":null,"rate_limits":{"primary":null,"secondary":null}}}"# + "\n"
    private let weekly = #"{"type":"event_msg","timestamp":"2026-11-24T09:59:00Z","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":19.0,"window_minutes":10080,"resets_at":1795663841},"secondary":null}}}"# + "\n"

    private func fixture(_ text: String, in root: URL, name: String = "rollout-limits.jsonl", mtime: Date? = nil) throws {
        let file = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: mtime ?? now], ofItemAtPath: file.path)
    }

    @Test func findsOlderNonNullWindowBehindNullRecords() throws {
        try withTemporaryDirectory { folder in
            try fixture(weekly + nulls, in: folder)
            guard case let .ok(windows, asOf) = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected a window")
                return
            }
            #expect(windows == [LimitWindow(name: "Weekly", usedPercent: 19, resetsAt: Date(timeIntervalSince1970: 1_795_663_841))])
            #expect(asOf == now - 60)
        }
    }

    @Test func reportsNoDataForNullWindows() throws {
        try withTemporaryDirectory { folder in
            try fixture(nulls, in: folder)
            guard case .noData = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected no data")
                return
            }
        }
    }

    @Test func skipsPartialLastLineAndReadsAcrossBlocks() throws {
        try withTemporaryDirectory { folder in
            let padding = "{\"padding\":\"" + String(repeating: "a", count: 65_350) + "\"}\n"
            let partial = weekly.replacingOccurrences(of: "19.0", with: "99.0").dropLast()
            try fixture(weekly + padding + partial, in: folder)
            guard case let .ok(windows, _) = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected a complete window")
                return
            }
            #expect(windows.first?.usedPercent == 19)
        }
    }

    @Test func triesOlderFilesButSkipsFilesPastTheCutoff() throws {
        try withTemporaryDirectory { folder in
            try fixture(nulls, in: folder, name: "newer.jsonl")
            try fixture(weekly, in: folder, name: "older.jsonl", mtime: now - 60)
            try fixture(weekly, in: folder, name: "stale.jsonl", mtime: now - 9 * 86_400)
            guard case .ok = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected to look past newest file")
                return
            }
            try FileManager.default.removeItem(at: folder.appendingPathComponent("older.jsonl"))
            guard case .noData = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected cutoff to exclude old file")
                return
            }
        }
    }
}
