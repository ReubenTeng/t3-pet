import Foundation

public struct LimitWindow: Equatable, Sendable {
    public let name: String
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(name: String, usedPercent: Double, resetsAt: Date?) {
        self.name = name
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public func isActive(at date: Date) -> Bool {
        resetsAt.map { $0 > date } ?? true
    }
}

public enum LimitStatus: Equatable, Sendable {
    case ok([LimitWindow], asOf: Date)
    case noData(String)
}

public enum CodexLimits {
    private typealias Reading = (windows: [LimitWindow], asOf: Date)

    private struct Record: Decodable {
        struct Payload: Decodable {
            struct Limits: Decodable {
                struct Window: Decodable {
                    let usedPercent: Double?
                    let windowMinutes: Int?
                    let resetsAt: Double?

                    var window: LimitWindow? {
                        guard let usedPercent, usedPercent.isFinite, let windowMinutes, windowMinutes > 0 else { return nil }
                        let name: String = switch windowMinutes {
                        case 300: "5-hour"
                        case 10_080: "Weekly"
                        default: "\(windowMinutes)-min"
                        }
                        return LimitWindow(name: name, usedPercent: usedPercent,
                                           resetsAt: resetsAt.map(Date.init(timeIntervalSince1970:)))
                    }
                }
                let primary, secondary: Window?
            }
            let type: String
            let rateLimits: Limits?
        }
        let type: String
        let timestamp: String?
        let payload: Payload
    }

    public static func latest(sessionsRoot: URL, now: Date) -> LimitStatus {
        latest(files: recentJSONLFiles(in: sessionsRoot, now: now), now: now)
    }

    package static func latest(files: [LogFile], now: Date) -> LimitStatus {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let newestFirst = files.sorted {
            $0.modifiedAt == $1.modifiedAt ? $0.url.path > $1.url.path : $0.modifiedAt > $1.modifiedAt
        }
        var latest: Reading?
        for file in newestFirst {
            if let latest, file.modifiedAt < latest.asOf { break }
            if let reading = try? fromTail(file.url, match: { line -> Reading? in
                guard line.range(of: limitMarker) != nil, let record = try? decoder.decode(Record.self, from: line),
                      record.type == "event_msg", record.payload.type == "token_count",
                      let limits = record.payload.rateLimits, let timestamp = parseISO8601(record.timestamp) else { return nil }
                let windows = [limits.primary?.window, limits.secondary?.window].compactMap { $0 }
                return windows.isEmpty ? nil : (windows, timestamp)
            }), latest.map({ reading.asOf > $0.asOf }) ?? true {
                latest = reading
            }
        }
        guard let latest else { return .noData("No rate limits in recent Codex logs") }
        let active = latest.windows.filter { $0.isActive(at: now) }
        return active.isEmpty ? .noData("Codex rate limits have expired") : .ok(active, asOf: latest.asOf)
    }

    private static let limitMarker = Data(#""rate_limits""#.utf8)

    private static func fromTail(_ url: URL, match: (Data) -> Reading?) throws -> Reading? {
        let file = try openLog(url)
        defer { try? file.close() }
        var end = try file.seekToEnd()
        var suffix = Data()
        var reachedFirstNewline = false
        while end > 0 {
            let count = min(64 * 1024, end)
            let start = end - count
            try file.seek(toOffset: start)
            var data = try file.read(upToCount: Int(count)) ?? Data()
            guard data.count == count else { return nil }
            data.append(suffix)
            var lineEnd = data.count
            while let newline = data[..<lineEnd].lastIndex(of: 0x0a) {
                if reachedFirstNewline, let status = match(data[(newline + 1)..<lineEnd]) { return status }
                reachedFirstNewline = true
                lineEnd = newline
            }
            suffix = Data(data[..<lineEnd])
            end = start
        }
        return reachedFirstNewline ? match(suffix) : nil
    }
}
