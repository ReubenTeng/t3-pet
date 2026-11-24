import Foundation
import SQLite3

enum SQLiteError: Error, CustomStringConvertible {
    case open(Int32, String), busy, prepare(Int32, String), step(Int32, String), invalid(String)

    var cannotOpen: Bool {
        switch self {
        case let .open(code, _), let .prepare(code, _): (code & 0xff) == SQLITE_CANTOPEN
        default: false
        }
    }

    var isTransient: Bool {
        if case .busy = self { return true }
        return cannotOpen
    }

    var description: String {
        switch self {
        case let .open(_, message), let .prepare(_, message), let .step(_, message), let .invalid(message): message
        case .busy: "T3 database is busy"
        }
    }
}

struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func text(_ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    func int(_ column: Int32) -> Int32 { sqlite3_column_int(statement, column) }

    func int64(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
}

final class SQLiteDatabase {
    private let connection: OpaquePointer

    init(readOnlyPath: String, busyTimeoutMs: Int32 = 250) throws {
        var handle: OpaquePointer?
        var uri = URLComponents(url: URL(filePath: readOnlyPath), resolvingAgainstBaseURL: false)!
        uri.queryItems = [URLQueryItem(name: "mode", value: "ro"), URLQueryItem(name: "readonly_shm", value: "1")]
        let result = sqlite3_open_v2(uri.string!, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open T3 database"
            sqlite3_close(handle)
            throw Self.isBusy(result) ? SQLiteError.busy : SQLiteError.open(result, message)
        }
        connection = handle
        sqlite3_busy_timeout(connection, busyTimeoutMs)
    }

    deinit { sqlite3_close(connection) }

    func query(_ sql: String, _ params: [String] = [], row: (SQLiteRow) -> Void) throws {
        var handle: OpaquePointer?
        let prepared = sqlite3_prepare_v2(connection, sql, -1, &handle, nil)
        guard prepared == SQLITE_OK, let handle else {
            throw Self.isBusy(prepared) ? SQLiteError.busy : SQLiteError.prepare(prepared, errorMessage)
        }
        defer { sqlite3_finalize(handle) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in params.enumerated() {
            let result = sqlite3_bind_text(handle, Int32(index + 1), value, -1, transient)
            guard result == SQLITE_OK else { throw SQLiteError.prepare(result, errorMessage) }
        }
        while true {
            let result = sqlite3_step(handle)
            switch result {
            case SQLITE_ROW: row(SQLiteRow(statement: handle))
            case SQLITE_DONE: return
            default: throw Self.isBusy(result) ? SQLiteError.busy : SQLiteError.step(result, errorMessage)
            }
        }
    }

    func tableColumns(_ table: String) throws -> Set<String> {
        var columns = Set<String>()
        try query("SELECT name FROM pragma_table_info(?)", [table]) { row in
            if let name = row.text(0) { columns.insert(name) }
        }
        return columns
    }

    private var errorMessage: String { String(cString: sqlite3_errmsg(connection)) }

    private static func isBusy(_ result: Int32) -> Bool {
        (result & 0xff) == SQLITE_BUSY || (result & 0xff) == SQLITE_LOCKED
    }
}
