import Foundation

/// A usage source. The fixed values have local logs or a known T3 instance; other values hold a T3
/// provider instance id, for example `cursor`.
public struct Provider: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let claude = Provider(rawValue: "claude")
    public static let codex = Provider(rawValue: "codex")
    public static let antigravity = Provider(rawValue: "antigravity")
    public static let geminiCLI = Provider(rawValue: "gemini-cli")
}

public struct TokenCounts: Codable, Equatable, Sendable {
    public var input, output, cacheRead, cacheWrite: Int

    public init(input: Int, output: Int, cacheRead: Int, cacheWrite: Int) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    static let zero = TokenCounts(input: 0, output: 0, cacheRead: 0, cacheWrite: 0)

    public var total: Int { Self.add(Self.add(input, output), Self.add(cacheRead, cacheWrite)) }

    static func += (lhs: inout TokenCounts, rhs: TokenCounts) {
        lhs.input = add(lhs.input, rhs.input)
        lhs.output = add(lhs.output, rhs.output)
        lhs.cacheRead = add(lhs.cacheRead, rhs.cacheRead)
        lhs.cacheWrite = add(lhs.cacheWrite, rhs.cacheWrite)
    }

    fileprivate static func add(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : sum
    }
}

public struct DailySpend: Equatable, Sendable {
    public let day: Date
    public let usd: Double?
    public let tokens: Int

    public init(day: Date, usd: Double?, tokens: Int) {
        self.day = day
        self.usd = usd
        self.tokens = tokens
    }

    static func week(_ models: [Date: [String: TokenCounts]], starting firstDay: Date,
                     calendar: Calendar, pricing: Pricing) -> [DailySpend] {
        (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay
            let (counts, cost, unpriced) = UsageScanner.totals(models[day] ?? [:], pricing: pricing)
            return DailySpend(day: day, usd: unpriced == 0 ? cost : nil, tokens: counts.total)
        }
    }
}

public struct UsageSummary: Equatable, Sendable {
    public let provider: Provider
    public let today: TokenCounts
    public let todayUSD: Double?
    public let todayUnpricedTokens: Int
    public let week: TokenCounts
    public let weekUSD: Double?
    public let unpricedTokens: Int
    public let daily: [DailySpend]

    public init(provider: Provider, today: TokenCounts, todayUSD: Double?, todayUnpricedTokens: Int,
                week: TokenCounts, weekUSD: Double?, unpricedTokens: Int, daily: [DailySpend]) {
        self.provider = provider
        self.today = today
        self.todayUSD = todayUSD
        self.todayUnpricedTokens = todayUnpricedTokens
        self.week = week
        self.weekUSD = weekUSD
        self.unpricedTokens = unpricedTokens
        self.daily = daily
    }
}

public final class UsageScanner {
    private struct GeminiUsage: Codable {
        let day: Date
        let model: String
        let counts: TokenCounts
    }

    private struct FileUsage: Codable {
        let provider: Provider
        var tail: TailState
        var modifiedAt: Date
        var model: String?
        var lastCodexTotal: LogTokens?
        var days: [Date: [String: TokenCounts]] = [:]
        var seen: [String: Date] = [:]
        var gemini: [String: GeminiUsage] = [:]

        mutating func add(day: Date, model: String, counts: TokenCounts) {
            days[day, default: [:]][model, default: .zero] += counts
        }
    }

    private struct Cache: Codable {
        let version: Int
        let calendar: String
        var files: [String: FileUsage] = [:]
    }

    private struct RatesRevision: Equatable {
        let modifiedAt: Date?
        let inode, size: UInt64?

        init?(_ file: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
            modifiedAt = attributes[.modificationDate] as? Date
            inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            size = (attributes[.size] as? NSNumber)?.uint64Value
        }
    }

    private let claudeRoot, codexRoot, cacheFile: URL
    private let geminiRoot: URL?
    private let loadPricing: () -> Pricing
    private let calendar: Calendar
    private(set) var linesParsed = 0

    package func pricing() -> Pricing { loadPricing() }

    public convenience init(claudeRoot: URL, codexRoot: URL, geminiRoot: URL? = nil, cacheFile: URL, pricing: Pricing,
                            calendar: Calendar = .autoupdatingCurrent) {
        self.init(claudeRoot: claudeRoot, codexRoot: codexRoot, geminiRoot: geminiRoot, cacheFile: cacheFile,
                  calendar: calendar, loadPricing: { pricing })
    }

    public convenience init(claudeRoot: URL, codexRoot: URL, geminiRoot: URL? = nil, cacheFile: URL, ratesFile: URL,
                            calendar: Calendar = .autoupdatingCurrent) {
        var revision: RatesRevision?
        var pricing = Pricing()
        self.init(claudeRoot: claudeRoot, codexRoot: codexRoot, geminiRoot: geminiRoot, cacheFile: cacheFile, calendar: calendar) {
            let current = RatesRevision(ratesFile)
            if current != revision {
                pricing = (try? Pricing(ratesFile: ratesFile)) ?? Pricing()
                revision = current
            }
            return pricing
        }
    }

    private init(claudeRoot: URL, codexRoot: URL, geminiRoot: URL?, cacheFile: URL,
                 calendar: Calendar, loadPricing: @escaping () -> Pricing) {
        self.claudeRoot = claudeRoot
        self.codexRoot = codexRoot
        self.geminiRoot = geminiRoot
        self.cacheFile = cacheFile
        self.loadPricing = loadPricing
        self.calendar = calendar
    }

    /// Day ranges that `scan` reports: the 7 local days up to and including today.
    public func weekStart(now: Date) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -6, to: today) ?? today
    }

    public func scan(now: Date, t3Usage: [Provider: [Date: [String: TokenCounts]]] = [:]) throws -> [UsageSummary] {
        try scan(now: now, codexFiles: recentJSONLFiles(in: codexRoot, now: now), t3Usage: t3Usage)
    }

    /// `t3Usage` holds the counts from `T3TurnUsage` for providers without a local usage log.
    /// The result has one summary for each of its keys, after the log-based summaries.
    package func scan(now: Date, codexFiles: [LogFile],
                      t3Usage: [Provider: [Date: [String: TokenCounts]]] = [:]) throws -> [UsageSummary] {
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let keepFrom = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        let cache = try scanFiles(now: now, keepFrom: keepFrom, codexFiles: codexFiles)
        let pricing = loadPricing()
        var summaries = [Provider.claude, .codex].map { provider in
            summarize(days(cache, provider: provider), provider: provider, today: today, weekStart: weekStart, pricing: pricing)
        }
        for (provider, days) in t3Usage.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            summaries.append(summarize([days], provider: provider, today: today, weekStart: weekStart, pricing: pricing))
        }
        let gemini = days(cache, provider: .geminiCLI)
        if gemini.contains(where: { $0.keys.contains { $0 >= weekStart && $0 <= today } }) {
            summaries.append(summarize(gemini, provider: .geminiCLI, today: today, weekStart: weekStart, pricing: pricing))
        }
        return summaries
    }

    private func scanFiles(now: Date, keepFrom: Date, codexFiles: [LogFile]) throws -> Cache {
        let stamp = "\(calendar.identifier):\(calendar.timeZone.identifier)"
        let data = try? Data(contentsOf: cacheFile)
        let stored = data.flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
        var cache = Cache(version: 4, calendar: stamp)
        let previous = stored?.version == cache.version && stored?.calendar == stamp ? stored?.files ?? [:] : [:]
        let logs: [(Provider, [LogFile])] = [(.claude, recentJSONLFiles(in: claudeRoot, now: now)),
                                            (.codex, codexFiles), (.geminiCLI, geminiFiles(now: now))]
        for (provider, files) in logs {
            for file in files {
                let fileID = provider.rawValue + ":" + file.url.path
                guard var stats = try? scanFile(file, provider: provider, previous: previous[fileID], keepFrom: keepFrom) else { continue }
                stats.days = stats.days.filter { day, _ in keepFrom <= day }
                stats.seen = stats.seen.filter { _, day in keepFrom <= day }
                stats.gemini = stats.gemini.filter { _, record in keepFrom <= record.day }
                cache.files[fileID] = stats
            }
        }
        try save(cache)
        return cache
    }

    private func geminiFiles(now: Date) -> [LogFile] {
        guard let geminiRoot,
              let projects = try? FileManager.default.contentsOfDirectory(at: geminiRoot, includingPropertiesForKeys: nil,
                                                                         options: .skipsHiddenFiles) else { return [] }
        return projects.flatMap { project in
            recentJSONLFiles(in: project.appendingPathComponent("chats"), now: now, recursive: false)
                .filter { $0.url.lastPathComponent.hasPrefix("session-") }
        }
    }

    private func save(_ cache: Cache) throws {
        let folder = cacheFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(cache)
        try data.write(to: cacheFile, options: .atomic)
    }

    private func scanFile(_ file: LogFile, provider: Provider, previous: FileUsage?, keepFrom: Date) throws -> FileUsage {
        if let previous, previous.modifiedAt == file.modifiedAt,
           previous.tail.inode == file.inode, previous.tail.size == file.size { return previous }
        let (lines, tail) = try JSONLTail.readNewLines(url: file.url, state: previous?.tail)
        var stats = previous.flatMap { tail.follows($0.tail) ? $0 : nil }
            ?? FileUsage(provider: provider, tail: tail, modifiedAt: file.modifiedAt)
        stats.tail = tail
        stats.modifiedAt = file.modifiedAt
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        linesParsed += lines.count
        for line in lines {
            switch provider {
            case .claude:
                guard line.range(of: Self.assistantMarker) != nil,
                      let record = try? decoder.decode(ClaudeRecord.self, from: line), record.type == "assistant",
                      record.message.model != "<synthetic>",
                      let timestamp = parseISO8601(record.timestamp), let usage = record.message.usage else { continue }
                let day = calendar.startOfDay(for: timestamp)
                guard keepFrom <= day else { continue }
                let messageID = record.message.id + ":" + (record.requestId ?? "")
                if stats.seen[messageID] != nil { continue }
                stats.seen[messageID] = day
                stats.add(day: day, model: record.message.model, counts: usage.claude)
            case .codex:
                guard (line.range(of: Self.contextMarker) != nil || line.range(of: Self.countMarker) != nil),
                      let record = try? decoder.decode(CodexRecord.self, from: line) else { continue }
                if record.type == "turn_context" {
                    stats.model = record.payload.model
                } else if record.type == "event_msg", record.payload.type == "token_count",
                          let info = record.payload.info, let usage = info.lastTokenUsage,
                          let timestamp = parseISO8601(record.timestamp) {
                    if let total = info.totalTokenUsage {
                        guard stats.lastCodexTotal != total else { continue }
                        stats.lastCodexTotal = total
                    }
                    let day = calendar.startOfDay(for: timestamp)
                    if keepFrom <= day { stats.add(day: day, model: stats.model ?? "", counts: usage.codex) }
                }
            case .geminiCLI:
                guard line.range(of: Self.geminiMarker) != nil,
                      let record = try? decoder.decode(GeminiRecord.self, from: line), record.type == "gemini" else { continue }
                stats.gemini[record.id] = nil
                guard let timestamp = parseISO8601(record.timestamp), let tokens = record.tokens else { continue }
                let day = calendar.startOfDay(for: timestamp)
                if keepFrom <= day {
                    let input = max(0, tokens.input ?? 0)
                    let cached = min(input, max(0, tokens.cached ?? 0))
                    let output = TokenCounts.add(max(0, tokens.output ?? 0), max(0, tokens.thoughts ?? 0))
                    let counts = TokenCounts(input: input - cached, output: output, cacheRead: cached, cacheWrite: 0)
                    stats.gemini[record.id] = GeminiUsage(day: day, model: record.model ?? "", counts: counts)
                }
            default:
                continue
            }
        }
        if provider == .geminiCLI && !lines.isEmpty {
            stats.days.removeAll(keepingCapacity: true)
            for entry in stats.gemini.values where keepFrom <= entry.day {
                stats.add(day: entry.day, model: entry.model, counts: entry.counts)
            }
        }
        return stats
    }

    private static let assistantMarker = Data(#""assistant""#.utf8)
    private static let contextMarker = Data(#""turn_context""#.utf8)
    private static let countMarker = Data(#""token_count""#.utf8)
    private static let geminiMarker = Data(#""gemini""#.utf8)

    private func days(_ cache: Cache, provider: Provider) -> [[Date: [String: TokenCounts]]] {
        cache.files.values.filter { $0.provider == provider }.map(\.days)
    }

    private func summarize(_ sources: [[Date: [String: TokenCounts]]], provider: Provider, today: Date, weekStart: Date,
                           pricing: Pricing) -> UsageSummary {
        var modelsByDay: [Date: [String: TokenCounts]] = [:]
        var weekByModel: [String: TokenCounts] = [:]
        for days in sources {
            for (day, models) in days where day >= weekStart && day <= today {
                for (model, counts) in models {
                    weekByModel[model, default: .zero] += counts
                    modelsByDay[day, default: [:]][model, default: .zero] += counts
                }
            }
        }
        let (todayCounts, todayUSD, todayUnpriced) = Self.totals(modelsByDay[today] ?? [:], pricing: pricing)
        let (weekCounts, weekUSD, weekUnpriced) = Self.totals(weekByModel, pricing: pricing)
        return UsageSummary(provider: provider, today: todayCounts, todayUSD: todayUSD, todayUnpricedTokens: todayUnpriced,
                            week: weekCounts, weekUSD: weekUSD, unpricedTokens: weekUnpriced,
                            daily: DailySpend.week(modelsByDay, starting: weekStart, calendar: calendar, pricing: pricing))
    }

    static func totals(_ models: [String: TokenCounts], pricing: Pricing, emptyCost: Double? = 0) -> (TokenCounts, Double?, Int) {
        var counts = TokenCounts.zero
        var cost: Double?
        var unpricedTokens = 0
        for model in models.keys.sorted() {
            guard let modelCounts = models[model] else { continue }
            counts += modelCounts
            if let price = pricing.cost(model: model, tokens: modelCounts) {
                cost = (cost ?? 0) + price
            } else {
                unpricedTokens = TokenCounts.add(unpricedTokens, modelCounts.total)
            }
        }
        return (counts, cost ?? (unpricedTokens == 0 ? emptyCost : nil), unpricedTokens)
    }
}

private struct ClaudeRecord: Decodable {
    struct Message: Decodable {
        let id, model: String
        let usage: LogTokens?
    }

    let type, timestamp: String
    let requestId: String?
    let message: Message
}

private struct CodexRecord: Decodable {
    struct Payload: Decodable {
        struct Info: Decodable { let lastTokenUsage, totalTokenUsage: LogTokens? }
        let type, model: String?
        let info: Info?
    }

    let type: String
    let timestamp: String?
    let payload: Payload
}

private struct GeminiRecord: Decodable {
    struct Tokens: Decodable { let input, output, cached, thoughts: Int? }

    let type, id: String
    let timestamp, model: String?
    let tokens: Tokens?

    enum CodingKeys: String, CodingKey {
        case type, id, timestamp, model, tokens
        case set = "$set", rewindTo = "$rewindTo"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard !fields.contains(.set), !fields.contains(.rewindTo) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a message"))
        }
        type = try fields.decode(String.self, forKey: .type)
        id = try fields.decode(String.self, forKey: .id)
        timestamp = try fields.decodeIfPresent(String.self, forKey: .timestamp)
        model = try fields.decodeIfPresent(String.self, forKey: .model)
        tokens = try fields.decodeIfPresent(Tokens.self, forKey: .tokens)
    }
}

private struct LogTokens: Codable, Equatable {
    let inputTokens, outputTokens, reasoningOutputTokens, totalTokens: Int?
    let cacheReadInputTokens, cacheCreationInputTokens, cachedInputTokens, cacheWriteInputTokens: Int?

    var claude: TokenCounts {
        TokenCounts(input: max(0, inputTokens ?? 0), output: max(0, outputTokens ?? 0),
                    cacheRead: max(0, cacheReadInputTokens ?? 0), cacheWrite: max(0, cacheCreationInputTokens ?? 0))
    }

    var codex: TokenCounts {
        let input = max(0, inputTokens ?? 0)
        let cached = max(0, cachedInputTokens ?? 0)
        return TokenCounts(input: max(0, input - cached), output: max(0, outputTokens ?? 0),
                           cacheRead: cached, cacheWrite: max(0, cacheWriteInputTokens ?? 0))
    }
}
