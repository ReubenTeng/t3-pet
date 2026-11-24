import Foundation

public struct ThreadSpend: Sendable {
    public let tokens: TokenCounts
    public let usd: Double?
}

package struct RankedThreadSpend: Identifiable, Equatable, Sendable {
    package let id, title: String
    package let projectName: String?
    package let usd: Double

    package init(id: String, title: String, projectName: String?, usd: Double) {
        self.id = id
        self.title = title
        self.projectName = projectName
        self.usd = usd
    }
}

public struct ThreadUsage: Sendable {
    public let totals: [String: ThreadSpend]
    fileprivate let recent: [String: [Date: Double]]
    fileprivate let names: [String: (String, String?)]

    package func topCost(since: Date) -> [RankedThreadSpend] {
        let ranked = recent.compactMap { id, days -> RankedThreadSpend? in
            let costs = days.keys.sorted().filter { $0 >= since }.compactMap { days[$0] }
            let usd = costs.reduce(0, +)
            guard usd > 0, let (title, projectName) = names[id] else { return nil }
            return RankedThreadSpend(id: id, title: title, projectName: projectName, usd: usd)
        }
        return Array(ranked.sorted {
            $0.usd == $1.usd ? $0.id < $1.id : $0.usd > $1.usd
        }.prefix(3))
    }
}

/// Reads the token counts that T3 Code records for each provider turn.
/// Antigravity writes no local usage log, so this is the only source for its spend.
public enum T3TurnUsage {
    private static let turnFields = """
        COALESCE(t.completed_at, t.started_at),
        COALESCE(s.model, json_extract(s.payload_json, '$.model'), ''),
        json_extract(t.payload_json, '$.turnTokenUsage.inputTokens'),
        json_extract(t.payload_json, '$.turnTokenUsage.cachedInputTokens'),
        json_extract(t.payload_json, '$.turnTokenUsage.cacheCreationTokens'),
        json_extract(t.payload_json, '$.turnTokenUsage.outputTokens')
        """

    private static let turnTables = """
        FROM orchestration_v2_projection_provider_turns t
        JOIN orchestration_v2_projection_provider_threads p ON p.provider_thread_id = t.provider_thread_id
        LEFT JOIN orchestration_v2_projection_provider_sessions s ON s.provider_session_id = p.provider_session_id
        """

    private static let availableUsage = """
        json_extract(t.payload_json, '$.turnTokenUsage') IS NOT NULL
        AND json_extract(t.payload_json, '$.turnTokenUsage.usageStatus') IS NOT 'unavailable'
        """

    /// Token counts for each local day and model, for turns that completed on or after `since`.
    /// T3 includes cache reads and writes in `inputTokens` and reasoning in `outputTokens`.
    public static func read(database: URL, driver: String, since: Date,
                            calendar: Calendar = .autoupdatingCurrent) throws -> [Date: [String: TokenCounts]] {
        let db = try SQLiteDatabase(readOnlyPath: database.path)
        let sql = """
            SELECT \(turnFields)
            \(turnTables)
            WHERE ? IN (p.driver, p.provider)
              AND COALESCE(t.completed_at, t.started_at) >= ?
              AND \(availableUsage)
            """
        // ISO 8601 UTC strings sort in time order. Start one day early, then filter by local day.
        let cutoff = (since - 86_400).ISO8601Format()
        let firstDay = calendar.startOfDay(for: since)
        var days: [Date: [String: TokenCounts]] = [:]
        try db.query(sql, [driver, cutoff]) { row in
            guard let timestamp = parseISO8601(row.text(0)) else { return }
            let day = calendar.startOfDay(for: timestamp)
            let counts = tokens(row)
            guard day >= firstDay, counts.total > 0 else { return }
            days[day, default: [:]][row.text(1) ?? "", default: .zero] += counts
        }
        return days
    }

    public static func byThread(database: URL, since: Date, pricing: Pricing,
                                calendar: Calendar = .autoupdatingCurrent) throws -> ThreadUsage {
        let db = try SQLiteDatabase(readOnlyPath: database.path)
        let sql = """
            SELECT \(turnFields), owner.thread_id, owner.title, project.title
            \(turnTables)
            JOIN orchestration_v2_projection_threads thread ON thread.thread_id = t.thread_id
            JOIN orchestration_v2_projection_threads owner ON owner.thread_id = CASE
                WHEN json_extract(thread.payload_json, '$.lineage.relationshipToParent') = 'subagent'
                THEN json_extract(thread.payload_json, '$.lineage.rootThreadId') ELSE thread.thread_id END
            LEFT JOIN projection_projects project ON project.project_id = owner.project_id
            WHERE owner.deleted_at IS NULL AND \(availableUsage)
            """
        let firstDay = calendar.startOfDay(for: since)
        let cutoff = (firstDay - 86_400).ISO8601Format()
        var totals: [String: [String: TokenCounts]] = [:]
        var recent: [String: [Date: [String: TokenCounts]]] = [:]
        var names: [String: (String, String?)] = [:]
        try db.query(sql) { row in
            guard let id = row.text(6), let title = row.text(7) else { return }
            let counts = tokens(row)
            guard counts.total > 0 else { return }
            names[id] = (title, row.text(8))
            let model = row.text(1) ?? ""
            totals[id, default: [:]][model, default: .zero] += counts
            if let time = row.text(0), time >= cutoff, let date = parseISO8601(time) {
                let day = calendar.startOfDay(for: date)
                if day >= firstDay { recent[id, default: [:]][day, default: [:]][model, default: .zero] += counts }
            }
        }
        func spend(_ models: [String: TokenCounts]) -> ThreadSpend {
            let (counts, usd, _) = UsageScanner.totals(models, pricing: pricing, emptyCost: nil)
            return ThreadSpend(tokens: counts, usd: usd)
        }
        return ThreadUsage(totals: totals.mapValues(spend),
                           recent: recent.mapValues { $0.compactMapValues { spend($0).usd } }, names: names)
    }

    private static func tokens(_ row: SQLiteRow) -> TokenCounts {
        let input = max(0, row.int64(2))
        let cached = min(max(0, row.int64(3)), input)
        let cacheWrite = max(0, row.int64(4))
        return TokenCounts(input: max(0, input - cached - cacheWrite), output: max(0, row.int64(5)),
                           cacheRead: cached, cacheWrite: cacheWrite)
    }
}
