import Darwin
import Foundation
import SQLite3

package struct FileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let seconds: Int
    let nanoseconds: Int

    package init?(_ path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }
}

public final class T3StateSource {
    private struct Runtime: Decodable { let pid: Int32 }

    private let database: URL
    private let runtimeFile: URL
    private let isProcessAlive: (Int32) -> Bool
    private let processIDs: () -> [Int32]
    private var schemaChecked = false
    private var lastGood: PetSnapshot?
    private var busyCount = 0
    private var cached: (db: FileStamp, wal: FileStamp?, readAt: Date, expiresAt: Date)?
    var queryHook: (() throws -> Void)? { didSet { cached = nil } }

    static let requiredColumns: [String: Set<String>] = [
        "orchestration_v2_projection_threads": ["thread_id", "project_id", "title", "archived_at", "deleted_at", "updated_at", "payload_json"],
        "orchestration_v2_projection_runs": ["run_id", "thread_id", "ordinal", "status", "requested_at", "completed_at"],
        "orchestration_v2_projection_runtime_requests": ["thread_id", "kind", "status"],
        "projection_projects": ["project_id", "title"],
    ]

    private static let threadQuery = """
        SELECT thread.thread_id, thread.project_id, project.title, thread.title, thread.updated_at,
            json_extract(thread.payload_json, '$.lastVisitedAt'),
            json_extract(thread.payload_json, '$.snoozedUntil'),
            json_extract(thread.payload_json, '$.lineage.relationshipToParent'),
            json_extract(thread.payload_json, '$.lineage.rootThreadId'),
            run.status, run.completed_at,
            EXISTS(SELECT 1 FROM orchestration_v2_projection_runtime_requests AS request
                   WHERE request.thread_id = thread.thread_id AND request.status = 'pending')
        FROM orchestration_v2_projection_threads AS thread
        LEFT JOIN projection_projects AS project ON project.project_id = thread.project_id
        LEFT JOIN orchestration_v2_projection_runs AS run ON run.run_id = (
            SELECT latest.run_id FROM orchestration_v2_projection_runs AS latest
            WHERE latest.thread_id = thread.thread_id ORDER BY latest.ordinal DESC LIMIT 1
        )
        WHERE thread.archived_at IS NULL AND thread.deleted_at IS NULL
        """

    public init(
        userDataDir: URL, database: URL? = nil,
        isProcessAlive: @escaping (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM },
        processIDs: @escaping () -> [Int32]
    ) {
        self.database = database ?? userDataDir.appendingPathComponent("statev2.sqlite")
        runtimeFile = userDataDir.appendingPathComponent("server-runtime.json")
        self.isProcessAlive = isProcessAlive
        self.processIDs = processIDs
    }

    private func t3ProcessID() -> Int32? {
        do {
            let data = try Data(contentsOf: runtimeFile)
            let runtime = try JSONDecoder().decode(Runtime.self, from: data)
            return runtime.pid > 0 && isProcessAlive(runtime.pid) ? runtime.pid : nil
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return processIDs().first { $0 > 0 && isProcessAlive($0) }
        } catch {
            return nil
        }
    }

    public func read(now: Date) -> PetSnapshot {
        let pid = t3ProcessID()
        let running = pid != nil
        let status: SourceStatus = running ? .ok : .t3NotRunning
        let path = database.path
        if running == false, FileManager.default.fileExists(atPath: path + "-shm") == false {
            schemaChecked = false
            cached = nil
            return remember(StateRules.snapshot(rows: [], now: now, source: status))
        }
        let dbStamp = FileStamp(path)
        let walStamp = FileStamp(path + "-wal")
        if let cached, let lastGood, lastGood.t3PID == pid, lastGood.source == status,
           cached.db == dbStamp, cached.wal == walStamp,
           cached.readAt <= now, now < cached.expiresAt {
            return lastGood
        }
        if cached?.db.inode != dbStamp?.inode || cached?.db.device != dbStamp?.device { schemaChecked = false }
        cached = nil
        do {
            try queryHook?()
            let db = try SQLiteDatabase(readOnlyPath: path)
            try checkSchema(db)
            let rows = try readRows(db)
            if let dbStamp {
                var expiresAt = Date.distantFuture
                for row in rows {
                    if let snooze = row.snoozedUntil, snooze > now { expiresAt = min(expiresAt, snooze) }
                    if running, row.latestRunStatus?.isActive == true {
                        let staleAt = row.updatedAt + StateRules.staleInterval
                        if staleAt > now { expiresAt = min(expiresAt, staleAt) }
                        else if staleAt == now { expiresAt = now }
                    }
                }
                cached = (dbStamp, walStamp, now, expiresAt)
            }
            return remember(StateRules.snapshot(rows: rows, now: now, source: status, t3PID: pid))
        } catch let error as SQLiteError where !running && error.cannotOpen {
            schemaChecked = false
            return remember(StateRules.snapshot(rows: [], now: now, source: status))
        } catch let error as SQLiteError where error.isTransient {
            schemaChecked = false
            busyCount += 1
            if busyCount < 3, let lastGood { return lastGood }
            return StateRules.snapshot(rows: [], now: now, source: .error(SQLiteError.busy.description))
        } catch {
            return fail(String(describing: error), now: now)
        }
    }

    private func remember(_ snapshot: PetSnapshot) -> PetSnapshot {
        busyCount = 0
        lastGood = snapshot
        return snapshot
    }

    private func fail(_ message: String, now: Date) -> PetSnapshot {
        schemaChecked = false
        busyCount = 0
        lastGood = nil
        return StateRules.snapshot(rows: [], now: now, source: .error(message))
    }

    private func checkSchema(_ db: SQLiteDatabase) throws {
        if schemaChecked { return }
        for table in Self.requiredColumns.keys.sorted() {
            let required = Self.requiredColumns[table] ?? []
            let missing = try required.subtracting(db.tableColumns(table))
            if missing.isEmpty { continue }
            let names = missing.sorted().joined(separator: ", ")
            throw SQLiteError.invalid("Missing columns in \(table): \(names)")
        }
        schemaChecked = true
    }

    private func readRows(_ db: SQLiteDatabase) throws -> [ThreadRow] {
        var rows: [ThreadRow] = []
        var invalidRow = false
        try db.query(Self.threadQuery) { row in
            guard let id = row.text(0), let title = row.text(3), let updatedAt = parseISO8601(row.text(4)) else {
                invalidRow = true
                return
            }
            rows.append(ThreadRow(id: id, projectId: row.text(1), projectName: row.text(2), title: title,
                                  rootThreadId: row.text(8), isSubagent: row.text(7) == "subagent",
                                  lastVisitedAt: parseISO8601(row.text(5)), snoozedUntil: parseISO8601(row.text(6)),
                                  updatedAt: updatedAt, latestRunStatus: row.text(9).flatMap(RunStatus.init(rawValue:)),
                                  latestRunCompletedAt: parseISO8601(row.text(10)), hasPendingRequest: row.int(11) != 0))
        }
        if invalidRow { throw SQLiteError.invalid("Invalid T3 thread data") }
        return rows
    }
}
