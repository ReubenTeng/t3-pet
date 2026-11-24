import Foundation
import SQLite3
import Testing
@testable import T3Pet
@testable import T3PetCore

struct T3TurnUsageTests {
    private let schema = """
        CREATE TABLE projection_projects (project_id TEXT PRIMARY KEY, title TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT PRIMARY KEY, project_id TEXT,
          title TEXT NOT NULL, deleted_at TEXT, payload_json TEXT NOT NULL);
        INSERT INTO projection_projects VALUES ('project', 'Test Project');
        INSERT INTO orchestration_v2_projection_threads VALUES
          ('t', 'project', 'Root thread', NULL, '{}'),
          ('child', 'project', 'Child thread', NULL, '{"lineage":{"relationshipToParent":"subagent","rootThreadId":"t"}}'),
          ('unknown', 'project', 'Unknown cost', NULL, '{}');
        CREATE TABLE orchestration_v2_projection_provider_sessions (provider_session_id TEXT PRIMARY KEY,
          thread_id TEXT, provider TEXT NOT NULL, status TEXT NOT NULL, model TEXT, updated_at TEXT NOT NULL,
          payload_json TEXT NOT NULL, driver TEXT, provider_instance_id TEXT);
        CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT PRIMARY KEY, thread_id TEXT,
          owner_node_id TEXT, provider TEXT NOT NULL, provider_session_id TEXT, status TEXT NOT NULL,
          first_run_ordinal INTEGER, last_run_ordinal INTEGER, updated_at TEXT NOT NULL, payload_json TEXT NOT NULL,
          driver TEXT, provider_instance_id TEXT);
        CREATE TABLE orchestration_v2_projection_provider_turns (provider_turn_id TEXT PRIMARY KEY, thread_id TEXT NOT NULL,
          provider_thread_id TEXT NOT NULL, node_id TEXT NOT NULL, run_attempt_id TEXT, ordinal INTEGER NOT NULL,
          status TEXT NOT NULL, started_at TEXT, completed_at TEXT, payload_json TEXT NOT NULL);
        INSERT INTO orchestration_v2_projection_provider_sessions VALUES
          ('s-ag', 't', 'antigravity', 'ready', 'gemini-4-neon', '', '{}', 'antigravity', 'antigravity'),
          ('s-cx', 't', 'codex', 'ready', 'gpt-5.5', '', '{}', 'codex', 'codex');
        INSERT INTO orchestration_v2_projection_provider_threads VALUES
          ('p-ag', 't', NULL, 'antigravity', 's-ag', 'idle', 1, 1, '2026-11-24T08:00:00Z',
           '{"contextUsage":{"usedTokens":910,"maxTokens":1000}}', 'antigravity', 'antigravity'),
          ('p-cx', 't', NULL, 'codex', 's-cx', 'idle', 1, 1, '2026-11-24T09:00:00Z',
           '{"contextUsage":{"usedTokens":850,"maxTokens":1000}}', 'codex', 'codex'),
          ('p-sub', 'child', NULL, 'codex', 's-cx', 'idle', 1, 1, '2026-11-24T10:00:00Z',
           '{"contextUsage":{"usedTokens":950,"maxTokens":1000}}', 'codex', 'codex'),
          ('p-gm', 't', NULL, 'acpRegistry_gemini_cli', NULL, 'idle', 1, 1, '', '{}', 'acpRegistry', 'acpRegistry_gemini_cli');
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
          ('today', 't', 'p-ag', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00.000Z',
           '{"turnTokenUsage":{"inputTokens":1000,"cachedInputTokens":600,"cacheCreationTokens":0,"outputTokens":50,"reasoningTokens":20}}'),
          ('yesterday', 't', 'p-ag', 'n', NULL, 2, 'completed', NULL, '2026-11-23T09:00:00.000Z',
           '{"turnTokenUsage":{"inputTokens":10,"cachedInputTokens":0,"outputTokens":1}}'),
          ('old', 't', 'p-ag', 'n', NULL, 3, 'completed', NULL, '2026-11-01T09:00:00.000Z',
           '{"turnTokenUsage":{"inputTokens":99999,"outputTokens":1}}'),
          ('no-usage', 't', 'p-ag', 'n', NULL, 4, 'running', '2026-11-24T09:30:00.000Z', NULL, '{}'),
          ('codex', 't', 'p-cx', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00.000Z',
           '{"turnTokenUsage":{"inputTokens":7,"outputTokens":7}}'),
          ('child', 'child', 'p-sub', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00Z',
           '{"turnTokenUsage":{"inputTokens":8,"outputTokens":9}}'),
          ('gemini', 'unknown', 'p-gm', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00Z',
           '{"turnTokenUsage":{"inputTokens":5}}');
        """

    private func withDatabase(sql: String = "", _ test: (URL) throws -> Void) throws {
        try withTemporaryDirectory { folder in
            let file = folder.appendingPathComponent("statev2.sqlite")
            try withConnection(to: file) { try execute(schema + "\n" + sql, on: $0) }
            try test(file)
        }
    }

    private func withConnection(to file: URL, _ action: (OpaquePointer) throws -> Void) throws {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        try #require(sqlite3_open(file.path, &connection) == SQLITE_OK)
        try action(#require(connection))
    }

    private func execute(_ sql: String, on connection: OpaquePointer) throws {
        let result = sqlite3_exec(connection, sql, nil, nil, nil)
        try #require(result == SQLITE_OK, "\(String(cString: sqlite3_errmsg(connection)))")
    }

    @Test func refreshesThreadUsageOnConsecutiveReadsWhenDatabaseChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("statev2.sqlite")
        try withConnection(to: file) { try execute(schema, on: $0) }
        let worker = UsageWorker(paths: AppPaths(home: folder, fixture: file))
        #expect(await worker.read().threads.contextWarnings == ["t": 85])

        try withConnection(to: file) { connection in
            try execute("UPDATE orchestration_v2_projection_provider_threads SET payload_json = '{}' WHERE provider_thread_id = 'p-cx'", on: connection)
        }
        try FileManager.default.setAttributes([.modificationDate: Date.now - 10], ofItemAtPath: file.path)
        #expect(await worker.read().threads.contextWarnings.isEmpty)
    }

    @Test func retriesThreadUsageAfterBusyReadWithoutDatabaseChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("statev2.sqlite")
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        try #require(sqlite3_open(file.path, &connection) == SQLITE_OK)
        let writer = try #require(connection)
        try execute(schema + "\nBEGIN EXCLUSIVE;", on: writer)
        let revision = try #require(FileStamp(file.path))
        let worker = UsageWorker(paths: AppPaths(home: folder, fixture: file))
        #expect(await worker.read().threads.contextWarnings.isEmpty)

        try execute("ROLLBACK;", on: writer)
        try #require(FileStamp(file.path) == revision)
        #expect(await worker.read().threads.contextWarnings == ["t": 85])
    }

    @Test func subtractsBothClaudeCacheCountsFromInput() throws {
        let sql = """
            INSERT INTO orchestration_v2_projection_provider_sessions VALUES
              ('s-cc', 't', 'claudeAgent', 'ready', 'claude-opus-5-5', '', '{}', 'claudeAgent', 'claudeAgent');
            INSERT INTO orchestration_v2_projection_provider_threads VALUES
              ('p-cc', 't', NULL, 'claudeAgent', 's-cc', 'idle', 1, 1, '', '{}', 'claudeAgent', 'claudeAgent');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES
              ('claude', 't', 'p-cc', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00Z',
               '{"turnTokenUsage":{"inputTokens":1000,"cachedInputTokens":600,"cacheCreationTokens":300,"outputTokens":50}}');
            """
        try withDatabase(sql: sql) { file in
            let since = try #require(parseISO8601("2026-11-18T00:00:00Z"))
            let days = try T3TurnUsage.read(database: file, driver: "claudeAgent", since: since)
            #expect(days.values.first?["claude-opus-5-5"] == TokenCounts(input: 100, output: 50, cacheRead: 600, cacheWrite: 300))
        }
    }

    @Test func excludesUnavailableAndEmptyTurns() throws {
        let sql = """
            INSERT INTO orchestration_v2_projection_threads VALUES
              ('unavailable', 'project', 'Unavailable', NULL, '{}'), ('empty', 'project', 'Empty', NULL, '{}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES
              ('unavailable', 'unavailable', 'p-ag', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00Z',
               '{"turnTokenUsage":{"usageStatus":"unavailable"}}'),
              ('unavailable-with-counts', 'unavailable', 'p-ag', 'n', NULL, 2, 'completed', NULL, '2026-11-24T09:00:00Z',
               '{"turnTokenUsage":{"usageStatus":"unavailable","inputTokens":200}}'),
              ('empty', 'empty', 'p-ag', 'n', NULL, 1, 'completed', NULL, '2026-11-24T09:00:00Z',
               '{"turnTokenUsage":{"inputTokens":0,"outputTokens":0}}'),
              ('empty-day', 'empty', 'p-ag', 'n', NULL, 2, 'completed', NULL, '2026-11-22T09:00:00Z',
               '{"turnTokenUsage":{}}');
            """
        try withDatabase(sql: sql) { file in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let since = try #require(parseISO8601("2026-11-18T00:00:00Z"))
            let today = try #require(parseISO8601("2026-11-24T00:00:00Z"))
            let days = try T3TurnUsage.read(database: file, driver: "antigravity", since: since, calendar: calendar)
            #expect(days.count == 2)
            #expect(days[today]?["gemini-4-neon"]?.input == 400)
            let pricing = try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json"))
            let usage = try T3TurnUsage.byThread(database: file, since: since, pricing: pricing, calendar: calendar)
            #expect(usage.totals["unavailable"] == nil)
            #expect(usage.totals["empty"] == nil)
            #expect(usage.topCost(since: since).map(\.id) == ["t"])
        }
    }

    @Test func doesNotRankZeroCostTurns() throws {
        try withDatabase { file in
            let since = try #require(parseISO8601("2026-11-18T00:00:00Z"))
            let rates = file.deletingLastPathComponent().appendingPathComponent("rates.json")
            try Data(#"{"gemini-4-neon":{"input_cost_per_token":0,"output_cost_per_token":0,"cache_read_input_token_cost":0}}"#.utf8)
                .write(to: rates)
            let pricing = try Pricing(ratesFile: rates)
            let usage = try T3TurnUsage.byThread(database: file, since: since, pricing: pricing)
            #expect(usage.totals["t"]?.usd == 0)
            #expect(usage.topCost(since: since).isEmpty)
        }
    }

    @Test func readsAntigravityTurnsByDayAndModel() throws {
        try withDatabase { file in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let since = Date(timeIntervalSince1970: 1_795_046_400) // 2026-11-18T00:00:00Z
            let days = try T3TurnUsage.read(database: file, driver: "antigravity", since: since, calendar: calendar)
            let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_795_514_400))
            #expect(days.count == 2)
            #expect(days[today]?["gemini-4-neon"] == TokenCounts(input: 400, output: 50, cacheRead: 600, cacheWrite: 0))
            #expect(days[today - 86_400]?["gemini-4-neon"] == TokenCounts(input: 10, output: 1, cacheRead: 0, cacheWrite: 0))
        }
    }

    @Test func matchesDriverOrProviderInstance() throws {
        try withDatabase { file in
            let since = Date(timeIntervalSince1970: 1_795_046_400)
            let driver = try T3TurnUsage.read(database: file, driver: "acpRegistry", since: since)
            let instance = try T3TurnUsage.read(database: file, driver: "acpRegistry_gemini_cli", since: since)
            #expect(driver.values.first?[""]?.input == 5)
            #expect(instance == driver)
        }
    }

    @Test func rollsUpThreadSpendAndRanksRecentPricedRoots() throws {
        try withDatabase { file in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let since = try #require(parseISO8601("2026-11-18T00:00:00Z"))
            let today = try #require(parseISO8601("2026-11-24T00:00:00Z"))
            let pricing = try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json"))
            let usage = try T3TurnUsage.byThread(database: file, since: since, pricing: pricing, calendar: calendar)
            let recentGemini = TokenCounts(input: 410, output: 51, cacheRead: 600, cacheWrite: 0)
            let allGemini = TokenCounts(input: 100_409, output: 52, cacheRead: 600, cacheWrite: 0)
            let codex = TokenCounts(input: 15, output: 16, cacheRead: 0, cacheWrite: 0)
            let codexCost = try #require(pricing.cost(model: "gpt-5.5", tokens: codex))
            let allCost = try #require(pricing.cost(model: "gemini-4-neon", tokens: allGemini)) + codexCost
            let recentCost = try #require(pricing.cost(model: "gemini-4-neon", tokens: recentGemini)) + codexCost
            #expect(usage.totals["t"]?.tokens == TokenCounts(input: 100_424, output: 68, cacheRead: 600, cacheWrite: 0))
            #expect(abs((usage.totals["t"]?.usd ?? 0) - allCost) < 1e-12)
            #expect(usage.totals["child"] == nil)
            #expect(usage.totals["unknown"]?.tokens.input == 5)
            #expect(usage.totals["unknown"]?.usd == nil)
            let top = usage.topCost(since: since)
            #expect(top.map(\.id) == ["t"])
            #expect(top.first?.title == "Root thread")
            #expect(top.first?.projectName == "Test Project")
            #expect(abs((top.first?.usd ?? 0) - recentCost) < 1e-12)
            #expect(usage.topCost(since: today + 86_400).isEmpty)
        }
    }

    @Test func readsRootContextWithoutSubagents() throws {
        try withDatabase { file in
            let warnings = try ProviderThreadContext.readWarnings(database: file)
            #expect(warnings == ["t": 85])
        }
    }

    @Test func scannerReportsAntigravityOnlyWhenGiven() throws {
        try withTemporaryDirectory { folder in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let now = Date(timeIntervalSince1970: 1_795_514_400)
            let scanner = UsageScanner(claudeRoot: folder.appendingPathComponent("claude"),
                                       codexRoot: folder.appendingPathComponent("codex"),
                                       cacheFile: folder.appendingPathComponent("cache.json"),
                                       pricing: try Pricing(ratesFile: usageFixtures.appendingPathComponent("rates.json")),
                                       calendar: calendar)
            #expect(try scanner.scan(now: now).map(\.provider) == [.claude, .codex])
            let counts = TokenCounts(input: 400, output: 50, cacheRead: 600, cacheWrite: 0)
            let summaries = try scanner.scan(now: now, t3Usage: [.antigravity: [calendar.startOfDay(for: now): ["gemini-4-neon": counts]]])
            let antigravity = try #require(summaries.first { $0.provider == .antigravity })
            #expect(antigravity.today == counts)
            #expect(antigravity.week == counts)
            let usd = try #require(antigravity.todayUSD)
            #expect(abs(usd - (400 * 3e-6 + 50 * 1.5e-5 + 600 * 1.5e-7)) < 1e-12)
        }
    }
}
