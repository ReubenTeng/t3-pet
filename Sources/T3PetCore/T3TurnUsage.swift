import Foundation

/// Reads the token counts that T3 Code records for each provider turn.
/// Antigravity writes no local usage log, so this is the only source for its spend.
public enum T3TurnUsage {
    /// Token counts for each local day and model, for turns that completed on or after `since`.
    /// T3 counts cached input as a part of `inputTokens`, and reasoning as a part of `outputTokens`.
    public static func read(database: URL, driver: String, since: Date,
                            calendar: Calendar = .autoupdatingCurrent) throws -> [Date: [String: TokenCounts]] {
        let db = try SQLiteDatabase(readOnlyPath: database.path)
        let sql = """
            SELECT COALESCE(t.completed_at, t.started_at),
                   COALESCE(s.model, json_extract(s.payload_json, '$.model'), ''),
                   json_extract(t.payload_json, '$.turnTokenUsage.inputTokens'),
                   json_extract(t.payload_json, '$.turnTokenUsage.cachedInputTokens'),
                   json_extract(t.payload_json, '$.turnTokenUsage.cacheCreationTokens'),
                   json_extract(t.payload_json, '$.turnTokenUsage.outputTokens')
            FROM orchestration_v2_projection_provider_turns t
            JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id = t.provider_thread_id
            LEFT JOIN orchestration_v2_projection_provider_sessions s ON s.provider_session_id = p.provider_session_id
            WHERE COALESCE(p.driver, p.provider) = ?
              AND COALESCE(t.completed_at, t.started_at) >= ?
              AND json_extract(t.payload_json, '$.turnTokenUsage') IS NOT NULL
            """
        // ISO 8601 UTC strings sort in time order. Start one day early, then filter by local day.
        let cutoff = (since - 86_400).ISO8601Format()
        let firstDay = calendar.startOfDay(for: since)
        var days: [Date: [String: TokenCounts]] = [:]
        try db.query(sql, [driver, cutoff]) { row in
            guard let timestamp = parseISO8601(row.text(0)) else { return }
            let day = calendar.startOfDay(for: timestamp)
            guard day >= firstDay else { return }
            let input = max(0, row.int64(2))
            let cached = min(max(0, row.int64(3)), input)
            let counts = TokenCounts(input: input - cached, output: max(0, row.int64(5)),
                                     cacheRead: cached, cacheWrite: max(0, row.int64(4)))
            days[day, default: [:]][row.text(1) ?? "", default: .zero] += counts
        }
        return days
    }
}
