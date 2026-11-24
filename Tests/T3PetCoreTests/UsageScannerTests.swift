import Foundation
import Testing
@testable import T3PetCore

struct UsageScannerTests {
    private var now: Date { Date(timeIntervalSince1970: 1_795_514_400) }

    private func scanner(_ folder: URL, zone: String = "UTC") throws -> UsageScanner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return UsageScanner(claudeRoot: folder.appendingPathComponent("claude"), codexRoot: folder.appendingPathComponent("codex"),
                            cacheFile: folder.appendingPathComponent("cache/usage-cache.json"),
                            pricing: try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json")), calendar: calendar)
    }

    private func copyFixture(_ relativePath: String, to folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: usageFixtures.appendingPathComponent(relativePath), to: file)
        try setMtime(file, to: now)
        return file
    }

    private func setMtime(_ file: URL, to date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    private func assistant(_ timestamp: String, id: String = "msg", tokens: Int = 5, model: String = "claude-opus-5-5") -> String {
        #"{"type":"assistant","timestamp":"\#(timestamp)","requestId":"req","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":\#(tokens)}}}"# + "\n"
    }

    @Test func dedupesClaudeAndIgnoresOtherMessages() throws {
        try withTemporaryDirectory { folder in
            _ = try copyFixture("claude/proj/a.jsonl", to: folder)
            let summary = try #require(scanner(folder).scan(now: now).first { $0.provider == .claude })
            #expect(summary.today == TokenCounts(input: 11, output: 7, cacheRead: 20, cacheWrite: 30))
            #expect(summary.week == summary.today)
            #expect(summary.todayUSD != nil)
        }
    }

    @Test func sumsCodexDeltas() throws {
        try withTemporaryDirectory { folder in
            _ = try copyFixture("codex/2026/11/24/rollout-x.jsonl", to: folder)
            let summary = try #require(scanner(folder).scan(now: now).first { $0.provider == .codex })
            #expect(summary.today == TokenCounts(input: 75, output: 22, cacheRead: 225, cacheWrite: 3))
            #expect(summary.todayUSD != nil)
        }
    }

    @Test func bucketsByRecordDateInLocalTime() throws {
        try withTemporaryDirectory { folder in
            let file = try copyFixture("claude/proj/a.jsonl", to: folder)
            let text = assistant("2026-11-25T07:30:00Z", id: "local-today", tokens: 10)
                + assistant("2026-11-25T08:30:00Z", id: "local-tomorrow", tokens: 100)
                + assistant("2026-11-18T08:30:00Z", id: "six-days", tokens: 20)
                + assistant("2026-11-18T07:30:00Z", id: "seven-days", tokens: 200)
            try Data(text.utf8).write(to: file)
            let scanDate = try Date.ISO8601FormatStyle().parse("2026-11-25T07:45:00Z")
            try setMtime(file, to: scanDate - 86_400)
            let summary = try #require(scanner(folder, zone: "America/Los_Angeles").scan(now: scanDate).first { $0.provider == .claude })
            #expect(summary.today.input == 10)
            #expect(summary.week.input == 30)
        }
    }

    @Test func scansOnlyNewLinesAndReusesCacheAcrossInstances() throws {
        try withTemporaryDirectory { folder in
            let file = try copyFixture("claude/proj/a.jsonl", to: folder)
            let initial = try scanner(folder)
            _ = try initial.scan(now: now)
            #expect(initial.linesParsed == 4)
            try append(assistant("2026-11-24T06:03:00Z"), to: file)
            try setMtime(file, to: now + 1)
            let current = try initial.scan(now: now + 2)
            #expect(current.first { $0.provider == .claude }?.today.input == 16)
            #expect(initial.linesParsed == 5)
            let reopened = try scanner(folder)
            #expect(try reopened.scan(now: now + 2) == current)
            #expect(reopened.linesParsed == 0)
        }
    }

    @Test func replacesTotalsAndReportsUnknownPrice() throws {
        try withTemporaryDirectory { folder in
            let file = try copyFixture("claude/proj/a.jsonl", to: folder)
            let reader = try scanner(folder)
            _ = try reader.scan(now: now)
            let text = assistant("2026-11-24T06:00:00Z", tokens: 9, model: "unknown-fixture-model")
            try Data(text.utf8).write(to: file)
            try setMtime(file, to: now + 1)
            let result = try #require(reader.scan(now: now + 2).first { $0.provider == .claude })
            #expect(result.today.input == 9)
            #expect(result.todayUSD == nil && result.weekUSD == nil)
            #expect(result.todayUnpricedTokens == 9 && result.unpricedTokens == 9)
        }
    }

    @Test func keepsKnownPricesAndSkipsSyntheticMessages() throws {
        try withTemporaryDirectory { folder in
            let file = try copyFixture("claude/proj/a.jsonl", to: folder)
            let text = assistant("2026-11-24T06:00:00Z", id: "real", tokens: 100, model: "<synthetic>")
                + assistant("2026-11-24T06:00:00Z", id: "real", tokens: 10)
                + assistant("2026-11-24T06:01:00Z", id: "today-unknown", tokens: 7, model: "unknown")
                + assistant("2026-11-23T06:01:00Z", id: "week-unknown", tokens: 9, model: "unknown")
            try Data(text.utf8).write(to: file)
            try setMtime(file, to: now)
            let summary = try #require(scanner(folder).scan(now: now).first { $0.provider == .claude })
            let rates = try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json"))
            let expected = try #require(rates.cost(model: "claude-opus-5-5", tokens: TokenCounts(input: 10, output: 0, cacheRead: 0, cacheWrite: 0)))
            #expect(summary.today.input == 17 && summary.week.input == 26)
            #expect(summary.todayUSD == expected && summary.weekUSD == expected)
            #expect(summary.todayUnpricedTokens == 7 && summary.unpricedTokens == 16)
        }
    }
}
