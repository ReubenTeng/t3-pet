import Foundation
import Testing
@testable import T3PetCore

@Suite(.serialized)
struct UsageScannerTests {
    private var now: Date { Date(timeIntervalSince1970: 1_795_514_400) }

    private func scanner(_ folder: URL, zone: String = "UTC") throws -> UsageScanner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return UsageScanner(claudeRoot: folder.appendingPathComponent("claude"), codexRoot: folder.appendingPathComponent("codex"),
                            geminiRoot: folder.appendingPathComponent("gemini"),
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

    @Test func dailySpendFillsSevenDaysAndKeepsUnknownCostNil() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let first = try #require(parseISO8601("2026-11-18T00:00:00Z"))
        let known = TokenCounts(input: 50, output: 0, cacheRead: 0, cacheWrite: 0)
        let unknown = TokenCounts(input: 100, output: 0, cacheRead: 0, cacheWrite: 0)
        let models = [first - 86_400: ["claude-opus-5-5": known],
                      first: ["claude-opus-5-5": known],
                      first + 5 * 86_400: ["unknown": unknown],
                      first + 6 * 86_400: ["claude-opus-5-5": known, "unknown": unknown]]
        let pricing = try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json"))
        let week = DailySpend.week(models, starting: first, calendar: calendar, pricing: pricing)
        #expect(week.map(\.day) == (0..<7).map { first + Double($0) * 86_400 })
        #expect(week.map(\.tokens) == [50, 0, 0, 0, 0, 100, 150])
        #expect(week.first?.usd == pricing.cost(model: "claude-opus-5-5", tokens: known))
        #expect(week[1].usd == 0)
        #expect(week[5].usd == nil)
        #expect(week[6].usd == nil)
    }

    @Test func geminiKeepsLastRecordAcrossScans() throws {
        try withTemporaryDirectory { folder in
            let chats = folder.appendingPathComponent("gemini/project/chats")
            try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
            let file = chats.appendingPathComponent("session-test.jsonl")
            func record(_ input: Int) -> String {
                #"{"type":"gemini","id":"reply","timestamp":"2026-11-24T09:00:00Z","model":"test","tokens":{"input":\#(input),"output":4,"cached":3,"thoughts":2,"tool":100,"total":130}}"#
            }
            let ignored = record(100).dropLast()
            let lines = [record(10), record(20), ignored + #", "$set":{}}"#,
                         ignored + #", "$rewindTo":"reply"}"#]
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
            try setMtime(file, to: now)
            let first = try scanner(folder)
            let initial = try #require(first.scan(now: now).first { $0.provider == .geminiCLI })
            #expect(first.linesParsed == 4)
            #expect(initial.today == TokenCounts(input: 17, output: 6, cacheRead: 3, cacheWrite: 0))

            let second = try scanner(folder)
            #expect(try second.scan(now: now).first { $0.provider == .geminiCLI } == initial)
            #expect(second.linesParsed == 0)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((record(30) + "\n").utf8))
            try setMtime(file, to: now + 1)
            let updated = try #require(second.scan(now: now + 1).first { $0.provider == .geminiCLI })
            #expect(second.linesParsed == 1)
            #expect(updated.today == TokenCounts(input: 27, output: 6, cacheRead: 3, cacheWrite: 0))
        }
    }

    @Test func dedupesCodexTotalsAcrossScansAndStillCountsNewUsage() throws {
        try withTemporaryDirectory { folder in
            func event(total: Int) -> String {
                #"{"type":"event_msg","timestamp":"2026-11-24T09:59:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(total),"total_tokens":\#(total)},"last_token_usage":{"input_tokens":5}}}}"# + "\n"
            }
            let directory = folder.appendingPathComponent("codex")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("counts.jsonl")
            try Data((event(total: 5) + event(total: 5)).utf8).write(to: file)
            try setMtime(file, to: now)
            func input() throws -> Int {
                try #require(scanner(folder).scan(now: now).first { $0.provider == .codex }).today.input
            }
            #expect(try input() == 5)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((event(total: 5) + event(total: 10)).utf8))
            try setMtime(file, to: now + 1)
            #expect(try input() == 10)
        }
    }

    @Test func unreadableLogDoesNotStopEitherProvider() throws {
        try withTemporaryDirectory { folder in
            let readable = try copyFixture("claude/proj/a.jsonl", to: folder)
            let unreadable = readable.deletingLastPathComponent().appendingPathComponent("unreadable.jsonl")
            try FileManager.default.copyItem(at: readable, to: unreadable)
            try FileManager.default.setAttributes([.posixPermissions: 0, .modificationDate: now], ofItemAtPath: unreadable.path)
            _ = try copyFixture("codex/2026/11/24/rollout-x.jsonl", to: folder)
            let totals = try scanner(folder).scan(now: now)
            #expect(totals.map(\.today.input) == [11, 75])
        }
    }

    @Test func pricesCachedUsageWhenRatesAppearAndDropsCorruptRates() throws {
        try withTemporaryDirectory { folder in
            _ = try copyFixture("claude/proj/a.jsonl", to: folder)
            let rates = folder.appendingPathComponent("rates.json")
            let reader = UsageScanner(claudeRoot: folder.appendingPathComponent("claude"),
                                      codexRoot: folder.appendingPathComponent("codex"),
                                      cacheFile: folder.appendingPathComponent("usage-cache.json"), ratesFile: rates)
            func summary() throws -> UsageSummary {
                try #require(reader.scan(now: now).first { $0.provider == .claude })
            }
            let unpriced = try summary()
            #expect(unpriced.todayUSD == nil && unpriced.today.input == 11)
            try FileManager.default.copyItem(at: usageFixtures.appendingPathComponent("rates.json"), to: rates)
            #expect(try summary().todayUSD != nil)
            try Data("corrupt".utf8).write(to: rates)
            #expect(try summary() == unpriced)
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

    @Test func defaultCalendarFollowsLocalTimeZoneChanges() throws {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        NSTimeZone.default = try #require(TimeZone(secondsFromGMT: 0))
        try withTemporaryDirectory { folder in
            let file = try copyFixture("claude/proj/a.jsonl", to: folder)
            try Data(assistant("2026-11-24T00:30:00Z").utf8).write(to: file)
            try setMtime(file, to: now)
            let reader = UsageScanner(claudeRoot: folder.appendingPathComponent("claude"),
                                      codexRoot: folder.appendingPathComponent("codex"),
                                      cacheFile: folder.appendingPathComponent("cache.json"),
                                      pricing: try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json")))
            #expect(try reader.scan(now: now).first { $0.provider == .claude }?.today.input == 5)
            NSTimeZone.default = try #require(TimeZone(secondsFromGMT: -3600))
            let totals = try #require(reader.scan(now: now).first { $0.provider == .claude })
            #expect(totals.today.input == 0)
            #expect(totals.week.input == 5)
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
