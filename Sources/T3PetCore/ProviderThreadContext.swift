import Foundation

package struct ProviderThreadContext {
    let threadID, providerThreadID: String
    let updatedAt: Date
    let usedTokens, maxTokens: Int

    static func latestWarnings(_ threads: [ProviderThreadContext]) -> [String: Int] {
        var latest: [String: ProviderThreadContext] = [:]
        for thread in threads {
            if let current = latest[thread.threadID],
               (thread.updatedAt, thread.providerThreadID) <= (current.updatedAt, current.providerThreadID) { continue }
            latest[thread.threadID] = thread
        }
        return latest.compactMapValues { thread in
            guard thread.maxTokens > 0 else { return nil }
            let fraction = Double(thread.usedTokens) / Double(thread.maxTokens)
            guard fraction >= 0.8 else { return nil }
            return Int((min(fraction, 1) * 100).rounded())
        }
    }

    package static func readWarnings(database: URL) throws -> [String: Int] {
        let db = try SQLiteDatabase(readOnlyPath: database.path)
        let sql = """
            SELECT p.thread_id, p.provider_thread_id, p.updated_at,
                   json_extract(p.payload_json, '$.contextUsage.usedTokens'),
                   json_extract(p.payload_json, '$.contextUsage.maxTokens')
            FROM orchestration_v2_projection_provider_threads p
            JOIN orchestration_v2_projection_threads t ON t.thread_id = p.thread_id
            WHERE t.deleted_at IS NULL
              AND COALESCE(json_extract(t.payload_json, '$.lineage.relationshipToParent'), '') != 'subagent'
            """
        var threads: [ProviderThreadContext] = []
        try db.query(sql) { row in
            guard let threadID = row.text(0), let providerThreadID = row.text(1),
                  let updatedAt = parseISO8601(row.text(2)) else { return }
            threads.append(ProviderThreadContext(threadID: threadID, providerThreadID: providerThreadID,
                                                 updatedAt: updatedAt, usedTokens: row.int64(3), maxTokens: row.int64(4)))
        }
        return latestWarnings(threads)
    }
}
