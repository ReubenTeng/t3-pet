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

    @Test func prefersNewestTimestampOverNewestFile() throws {
        try withTemporaryDirectory { folder in
            let resumed = weekly.replacingOccurrences(of: "09:59:00", with: "09:00:00")
                .replacingOccurrences(of: "19.0", with: "42.0")
            try fixture(resumed, in: folder, name: "resumed.jsonl", mtime: now)
            try fixture(weekly, in: folder, name: "current.jsonl", mtime: now - 30)
            #expect(CodexLimits.latest(sessionsRoot: folder, now: now) == .ok([
                LimitWindow(name: "Weekly", usedPercent: 19, resetsAt: Date(timeIntervalSince1970: 1_795_663_841)),
            ], asOf: now - 60))
        }
    }

    @Test func dropsExpiredWindowsFromLatestRecord() throws {
        try withTemporaryDirectory { folder in
            let expired = weekly.replacingOccurrences(of: "1795663841", with: "1795514400")
            let mixed = expired.replacingOccurrences(of: #""secondary":null"#, with:
                #""secondary":{"used_percent":10,"window_minutes":300}"#)
            try fixture(mixed, in: folder)
            #expect(CodexLimits.latest(sessionsRoot: folder, now: now) == .ok([
                LimitWindow(name: "5-hour", usedPercent: 10, resetsAt: nil),
            ], asOf: now - 60))
            try fixture(weekly.replacingOccurrences(of: "09:59:00", with: "09:58:00") + expired, in: folder)
            guard case .noData = CodexLimits.latest(sessionsRoot: folder, now: now) else {
                Issue.record("Expected no data when the latest record has only expired windows")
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
