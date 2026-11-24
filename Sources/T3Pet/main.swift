import AppKit
import T3PetCore

let home = FileManager.default.homeDirectoryForCurrentUser

if CommandLine.arguments.contains("--dump-state") {
    let stateReader = T3StateSource(userDataDir: home.appendingPathComponent(".t3/userdata"), processIDs: {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.t3tools.t3code").map(\.processIdentifier)
    })
    let snapshot = stateReader.read(now: .now)
    print("Source: \(snapshot.source); pet: \(snapshot.petState); needs input: \(snapshot.needsInputCount)")
    for thread in snapshot.threads {
        print("\(thread.state)\t\(thread.title)")
    }
} else if CommandLine.arguments.contains("--dump-usage") {
    do {
        let start = Date.now
        let rates = home.appendingPathComponent(".t3/userdata/usage-model-rates.json")
        let cache = home.appendingPathComponent("Library/Application Support/T3Pet/usage-cache.json")
        let scanner = UsageScanner(claudeRoot: home.appendingPathComponent(".claude/projects"),
                                   codexRoot: home.appendingPathComponent(".codex/sessions"),
                                   cacheFile: cache, pricing: try Pricing(ratesFile: rates))
        for summary in try scanner.scan(now: start) {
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
    if CommandLine.arguments.contains("--no-claude") {
        print("Claude: skipped (--no-claude)")
    } else {
        printLimits("Claude", await ClaudeLimits().fetch(now: now))
    }
} else {
    NSApplication.shared.run()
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
