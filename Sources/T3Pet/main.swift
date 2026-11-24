import AppKit
import T3PetCore

let home = FileManager.default.homeDirectoryForCurrentUser
let args = CommandLine.arguments
let noClaude = args.contains("--no-claude") || ProcessInfo.processInfo.environment["T3PET_NO_CLAUDE"] == "1"
let fixture: URL?
if let index = args.firstIndex(of: "--state-db") {
    guard args.indices.contains(index + 1), !args[index + 1].hasPrefix("--") else {
        print("--state-db needs a database path")
        exit(EXIT_FAILURE)
    }
    fixture = URL(fileURLWithPath: args[index + 1]).standardizedFileURL
} else {
    fixture = nil
}
let paths = AppPaths(home: home, fixture: fixture)

#if DEBUG
if let index = args.firstIndex(of: "--render-previews") {
    guard fixture != nil, args.indices.contains(index + 1), !args[index + 1].hasPrefix("--") else {
        print("--render-previews needs an output directory and --state-db <fixture>")
        exit(EXIT_FAILURE)
    }
    do {
        let directory = URL(filePath: args[index + 1], directoryHint: .isDirectory)
        try PreviewRenderer.write(snapshot: paths.stateSource().read(now: .now), to: directory)
        exit(EXIT_SUCCESS)
    } catch {
        print("Could not render previews: \(error)")
        exit(EXIT_FAILURE)
    }
}
#endif

if args.contains("--dump-state") {
    let stateReader = paths.stateSource()
    let snapshot = stateReader.read(now: .now)
    print("Source: \(snapshot.source); pet: \(snapshot.petState); needs input: \(snapshot.needsInputCount)")
    for thread in snapshot.threads {
        print("\(thread.state)\t\(thread.id)\t\(thread.title)")
    }
} else if CommandLine.arguments.contains("--dump-usage") {
    do {
        let start = Date.now
        let rates = home.appendingPathComponent(".t3/userdata/usage-model-rates.json")
        let cache = home.appendingPathComponent("Library/Application Support/T3Pet/usage-cache.json")
        let scanner = UsageScanner(claudeRoot: home.appendingPathComponent(".claude/projects"),
                                   codexRoot: paths.sessions, geminiRoot: paths.geminiLogs,
                                   cacheFile: cache, ratesFile: rates)
        let settings = home.appendingPathComponent(".t3/userdata/settings.json")
        let providers = ActiveProviders.read(settingsFile: settings) ?? ActiveProviders.fallback
        print("active: " + providers.map { "\($0.name) (\($0.instanceId))" }.joined(separator: ", "))
        let t3Usage = ActiveProviders.t3Usage(for: providers, database: paths.database,
                                              since: scanner.weekStart(now: start)) { row, error in
            print("\(row.instanceId): cannot read the T3 database (\(error))")
        }
        let active = Set(providers.map(\.provider))
        for summary in try scanner.scan(now: start, t3Usage: t3Usage) where active.contains(summary.provider) {
            print("\(summary.provider.rawValue) today: \(formatUsage(summary.today, usd: summary.todayUSD, unpricedTokens: summary.todayUnpricedTokens))")
            print("\(summary.provider.rawValue) 7d: \(formatUsage(summary.week, usd: summary.weekUSD, unpricedTokens: summary.unpricedTokens))")
        }
        print(String(format: "Scan time: %.3f s", Date.now.timeIntervalSince(start)))
    } catch {
        print("Usage scan failed: \(error.localizedDescription)")
        exit(EXIT_FAILURE)
    }
} else if CommandLine.arguments.contains("--dump-limits") {
    let now = Date.now
    let sessions = home.appendingPathComponent(".codex/sessions")
    printLimits("Codex", CodexLimits.latest(sessionsRoot: sessions, now: now))
    if noClaude {
        print("Claude: skipped")
    } else {
        printLimits("Claude", await ClaudeLimits().fetch(now: now))
    }
} else {
    let app = NSApplication.shared
    let controller = AppController(paths: paths, noClaude: noClaude)
    app.setActivationPolicy(.accessory)
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
}

func formatUsage(_ counts: TokenCounts, usd: Double?, unpricedTokens: Int) -> String {
    let cost = usd.map { String(format: "$%.2f", $0) } ?? "—"
    let unpriced = unpricedTokens > 0 ? " (\(unpricedTokens) unpriced tokens)" : ""
    return "input \(counts.input), output \(counts.output), cache read \(counts.cacheRead), cache write \(counts.cacheWrite); \(cost)\(unpriced)"
}

func printLimits(_ provider: String, _ status: LimitStatus) {
    switch status {
    case let .noData(reason):
        print("\(provider): no data (\(reason))")
    case let .ok(windows, asOf):
        print("\(provider) as of \(asOf.ISO8601Format())")
        for window in windows {
            let percent = String(format: "%.1f%%", window.usedPercent)
            let reset = window.resetsAt?.ISO8601Format() ?? "—"
            print("  \(window.name): \(percent) used; resets \(reset)")
        }
    }
}
