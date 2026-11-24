import Foundation
import SQLite3
import Testing
@testable import T3PetCore

struct T3StateSourceTests {
    private let date = "2026-11-24T10:00:00.000Z"
    private let now = Date(timeIntervalSince1970: 1_795_514_400)

    private func withFixture(
        database: Bool = true, runtime: Bool = true, sql: String = "", _ test: (URL) throws -> Void
    ) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if runtime {
            try Data(#"{"pid":123}"#.utf8).write(to: folder.appendingPathComponent("server-runtime.json"))
        }
        if database {
            let schema = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("scripts/make-fixture-db.sql")
            let definition = try String(contentsOf: schema, encoding: .utf8)
            let path = folder.appendingPathComponent("statev2.sqlite").path
            var connection: OpaquePointer?
            defer { sqlite3_close(connection) }
            try #require(sqlite3_open(path, &connection) == SQLITE_OK)
            let result = sqlite3_exec(connection, "PRAGMA journal_mode=WAL;\n" + definition + sql, nil, nil, nil)
            try #require(result == SQLITE_OK, "\(String(cString: sqlite3_errmsg(connection)))")
            try test(folder)
            return
        }
        try test(folder)
    }

    private func source(_ folder: URL, alive: @escaping (Int32) -> Bool) -> T3StateSource {
        T3StateSource(userDataDir: folder, isProcessAlive: alive, processIDs: { [] })
    }

    private func thread(_ id: String, archived: Bool = false) -> String {
        """
        INSERT INTO orchestration_v2_projection_threads
        (thread_id, project_id, title, default_provider, runtime_mode, interaction_mode,
         created_at, updated_at, archived_at, payload_json)
        VALUES ('\(id)', 'project', '\(id)', 'codex', 'auto', 'default', '\(date)', '\(date)',
                \(archived ? "'\(date)'" : "NULL"), '{}');
        """
    }

    private func run(_ id: String, _ ordinal: Int, _ status: String) -> String {
        """
        INSERT INTO orchestration_v2_projection_runs
        (run_id, thread_id, ordinal, provider, status, requested_at, completed_at, payload_json)
        VALUES ('\(id)-\(ordinal)', '\(id)', \(ordinal), 'codex', '\(status)', '\(date)',
                \(status == "running" ? "NULL" : "'\(date)'"), '{}');
        """
    }

    @Test func readsThreeStates() throws {
        let pending = """
        INSERT INTO orchestration_v2_projection_runtime_requests
        (runtime_request_id, thread_id, node_id, kind, status, created_at, payload_json)
        VALUES ('request', 'A', 'node', 'user_input', 'pending', '\(date)', '{}');
        """
        let sql = thread("A") + thread("B") + thread("C") + thread("D", archived: true)
            + run("B", 1, "running") + run("C", 1, "completed") + pending
        try withFixture(sql: sql) { folder in
            let source = source(folder, alive: { $0 == 123 })
            let snapshot = source.read(now: now)
            #expect(snapshot.threads.map(\.id) == ["A", "C", "B"])
            #expect(snapshot.threads.map(\.state) == [.needsInput, .ready, .running])
            #expect(snapshot.petState == .needsInput)
        }
    }

    @Test func latestRunByOrdinal() throws {
        try withFixture(sql: thread("A") + run("A", 2, "completed") + run("A", 1, "failed")) { folder in
            #expect(source(folder, alive: { _ in true }).read(now: now).petState == .ready)
        }
    }

    @Test func projectNameJoined() throws {
        let project = """
        INSERT INTO projection_projects (project_id, title, workspace_root, scripts_json, created_at, updated_at)
        VALUES ('project', 'Project Title', '/tmp/project', '[]', '\(date)', '\(date)');
        """
        try withFixture(sql: thread("A") + project) { folder in
            let snapshot = source(folder, alive: { _ in true }).read(now: now)
            #expect(snapshot.threads.first?.projectName == "Project Title")
        }
    }

    @Test func missingRuntimeFileIsNotRunning() throws {
        try withFixture(runtime: false) { folder in
            let snapshot = source(folder, alive: { _ in true }).read(now: now)
            #expect(snapshot.source == .t3NotRunning)
            #expect(snapshot.petState == .sleeping)
        }
    }

    @Test func deadPidIsNotRunning() throws {
        try withFixture { folder in
            #expect(source(folder, alive: { _ in false }).read(now: now).source == .t3NotRunning)
        }
    }

    @Test func fallsBackOnlyWhenRuntimeFileIsMissing() throws {
        try withFixture(runtime: false) { folder in
            let source = T3StateSource(userDataDir: folder, isProcessAlive: { $0 == 456 }, processIDs: { [456] })
            let file = folder.appendingPathComponent("server-runtime.json")
            #expect(source.read(now: now).source == .ok)
            try Data(#"{"pid":123}"#.utf8).write(to: file)
            #expect(source.read(now: now).source == .t3NotRunning)
            try Data("not JSON".utf8).write(to: file)
            #expect(source.read(now: now).source == .t3NotRunning)
        }
    }

    @Test func suppressesFinishNotificationsAfterServerPIDChanges() throws {
        try withFixture(sql: thread("A") + run("A", 1, "running")) { folder in
            let source = source(folder, alive: { _ in true })
            let previous = source.read(now: now)
            #expect(previous.petState == .running)

            try Data(#"{"pid":456}"#.utf8).write(to: folder.appendingPathComponent("server-runtime.json"))
            let restarted = source.read(now: now)
            #expect(restarted != previous)

            var writer: OpaquePointer?
            defer { sqlite3_close(writer) }
            try #require(sqlite3_open(folder.appendingPathComponent("statev2.sqlite").path, &writer) == SQLITE_OK)
            let recover = "UPDATE orchestration_v2_projection_runs SET status = 'failed', completed_at = '\(date)';"
            try #require(sqlite3_exec(writer, recover, nil, nil, nil) == SQLITE_OK)
            let recovered = source.read(now: now + 1)
            #expect(recovered.petState == .blocked)
            #expect(StateRules.finishedThreads(previous: previous, current: recovered).isEmpty)
            #expect(StateRules.finishedThreads(previous: restarted, current: recovered).map(\.id) == ["A"])
        }
    }

    @Test func unavailableDatabaseWhileRunningUsesBusyGracePeriod() throws {
        try withFixture(sql: thread("A") + run("A", 1, "running")) { folder in
            let source = source(folder, alive: { _ in true })
            let good = source.read(now: now)
            #expect(good.petState == .running)
            source.queryHook = { throw SQLiteError.open(SQLITE_CANTOPEN, "Cannot open") }
            #expect(source.read(now: now + 1) == good)
            source.queryHook = { throw SQLiteError.prepare(SQLITE_CANTOPEN, "Cannot prepare") }
            #expect(source.read(now: now + 2) == good)
            #expect(source.read(now: now + 3).source == .error(SQLiteError.busy.description))

            let stopped = self.source(folder, alive: { _ in false })
            stopped.queryHook = { throw SQLiteError.prepare(SQLITE_CANTOPEN, "Cannot prepare") }
            #expect(stopped.read(now: now).source == .t3NotRunning)
        }
    }

    @Test func missingColumnIsSourceError() throws {
        let table = "orchestration_v2_projection_runs"
        try withFixture(sql: "ALTER TABLE \(table) DROP COLUMN status;") { folder in
            let snapshot = source(folder, alive: { _ in true }).read(now: now)
            guard case let .error(text) = snapshot.source else { Issue.record("Expected source error"); return }
            #expect(text.contains(table) && text.contains("status"))
        }
    }

    @Test func missingDbFileWhileRunningIsError() throws {
        try withFixture(database: false) { folder in
            let snapshot = source(folder, alive: { _ in true }).read(now: now)
            guard case .error = snapshot.source else { Issue.record("Expected source error"); return }
            #expect(snapshot.petState == .blocked)
        }
    }

    @Test func missingDbFileWhileNotRunningIsSleeping() throws {
        try withFixture(database: false, runtime: false) { folder in
            let snapshot = source(folder, alive: { _ in true }).read(now: now)
            #expect(snapshot.source == .t3NotRunning)
            #expect(snapshot.petState == .sleeping)
        }
    }

    @Test func busyKeepsLastSnapshot() throws {
        try withFixture(sql: thread("A") + run("A", 1, "running")) { folder in
            let source = source(folder, alive: { _ in true })
            let good = source.read(now: now)
            #expect(good.petState == .running)
            source.queryHook = { throw SQLiteError.busy }
            #expect(source.read(now: now + 1) == good)
            #expect(source.read(now: now + 2) == good)
            guard case .error = source.read(now: now + 3).source else { Issue.record("Expected source error"); return }
            source.queryHook = nil
            #expect(source.read(now: now + 4) == good)
            source.queryHook = { throw SQLiteError.busy }
            #expect(source.read(now: now + 5) == good)
        }
    }

    @Test func unchangedFilesSkipQueryUntilTimeOrWALChanges() throws {
        let sql = thread("A") + run("A", 1, "running") + """
        UPDATE orchestration_v2_projection_threads SET payload_json = '{"snoozedUntil":"2026-11-24T10:01:00Z"}';
        """
        try withFixture(sql: sql) { folder in
            let source = source(folder, alive: { _ in true })
            var queries = 0
            source.queryHook = { queries += 1 }
            let start = try #require(parseISO8601(date))
            #expect(source.read(now: start).threads.isEmpty)
            #expect(source.read(now: start + 1).threads.isEmpty)
            #expect(queries == 1)
            #expect(source.read(now: start + 60).petState == .running)
            #expect(source.read(now: start + StateRules.staleInterval + 1).threads.first?.isStale == true)
            #expect(queries == 3)

            var writer: OpaquePointer?
            defer { sqlite3_close(writer) }
            try #require(sqlite3_open(folder.appendingPathComponent("statev2.sqlite").path, &writer) == SQLITE_OK)
            let update = "UPDATE orchestration_v2_projection_runs SET status = 'waiting';"
            try #require(sqlite3_exec(writer, update, nil, nil, nil) == SQLITE_OK)
            #expect(source.read(now: start + StateRules.staleInterval + 2).petState == .needsInput)
            #expect(queries == 4)
        }
    }
}
