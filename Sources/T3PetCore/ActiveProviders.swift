import Foundation

/// A provider row in the tray: an enabled T3 provider instance and the usage source that feeds it.
public struct ProviderRow: Equatable, Hashable, Sendable {
    public let provider: Provider
    public let name: String
    /// The T3 provider instance id, for example `claudeAgent` or `antigravity`.
    public let instanceId: String
    /// True when the spend comes from the T3 database, because the provider has no local usage log.
    public let readsT3Database: Bool
    /// Plan limits exist only for Claude and Codex.
    public var hasLimits: Bool { provider == .claude || provider == .codex }

    public init(provider: Provider, name: String, instanceId: String, readsT3Database: Bool) {
        self.provider = provider
        self.name = name
        self.instanceId = instanceId
        self.readsT3Database = readsT3Database
    }
}

/// Reads which provider instances are enabled in T3 Code (`settings.json`, key `providerInstances`).
/// The pet reads only the instance id, `driver`, `displayName` and `enabled` fields. It ignores all other
/// fields, because some of them hold credentials.
public enum ActiveProviders {
    /// Instances that T3 enables when `settings.json` does not mention them.
    static let enabledByDefault: Set<String> = ["claudeAgent", "codex"]

    static let knownNames: [String: String] = [
        "claudeAgent": "Claude", "codex": "Codex", "antigravity": "Antigravity", "acpRegistry_gemini_cli": "Gemini CLI",
        "cursor": "Cursor", "grok": "Grok", "opencode": "OpenCode", "kiro": "Kiro", "pi": "Pi", "muse": "Muse Code",
        "fx": "fx",
    ]

    /// Providers with their own local usage log. Others use the token counts in the T3 database.
    static let logProviders: [String: Provider] = [
        "claudeAgent": .claude, "codex": .codex, "acpRegistry_gemini_cli": .geminiCLI,
    ]

    /// Fallback when `settings.json` cannot be read: the two default providers.
    public static let fallback = [row(id: "claudeAgent", displayName: nil), row(id: "codex", displayName: nil)]

    /// Enabled provider rows in tray order, or nil when the file is missing or not valid.
    public static func read(settingsFile: URL) -> [ProviderRow]? {
        guard let data = try? Data(contentsOf: settingsFile) else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> [ProviderRow]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let instances = object["providerInstances"] as? [String: Any] ?? [:]
        var enabled: [String: String?] = [:]
        for id in enabledByDefault { enabled[id] = .some(nil) }
        for (id, value) in instances {
            guard let fields = value as? [String: Any] else { continue }
            let isEnabled = fields["enabled"] as? Bool ?? enabledByDefault.contains(id)
            if isEnabled {
                enabled[id] = .some(fields["displayName"] as? String)
            } else {
                enabled[id] = nil
            }
        }
        let order = ["claudeAgent", "codex", "antigravity", "acpRegistry_gemini_cli"]
        let rows = enabled.map { row(id: $0.key, displayName: $0.value) }
        return rows.sorted { lhs, rhs in
            let left = order.firstIndex(of: lhs.instanceId) ?? order.count
            let right = order.firstIndex(of: rhs.instanceId) ?? order.count
            return left == right ? lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending : left < right
        }
    }

    static func row(id: String, displayName: String?) -> ProviderRow {
        let name = displayName.flatMap { $0.isEmpty ? nil : $0 } ?? knownNames[id] ?? id
        if let provider = logProviders[id] {
            return ProviderRow(provider: provider, name: name, instanceId: id, readsT3Database: false)
        }
        return ProviderRow(provider: Provider(rawValue: id), name: name, instanceId: id, readsT3Database: true)
    }
}

extension ActiveProviders {
    /// Token counts from the T3 database for each row that has no local usage log.
    /// A row whose read fails is left out, and `onError` gets the error.
    public static func t3Usage(for rows: [ProviderRow], database: URL, since: Date,
                               calendar: Calendar = .autoupdatingCurrent,
                               onError: (ProviderRow, Error) -> Void = { _, _ in })
        -> [Provider: [Date: [String: TokenCounts]]] {
        var result: [Provider: [Date: [String: TokenCounts]]] = [:]
        for row in rows where row.readsT3Database {
            do {
                result[row.provider] = try T3TurnUsage.read(database: database, driver: row.instanceId,
                                                            since: since, calendar: calendar)
            } catch {
                onError(row, error)
            }
        }
        return result
    }
}
