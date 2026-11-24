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
            print("\(summary.provider.rawValue) today: \(formatUsage(summary.today, usd: summary.todayUSD))")
            print("\(summary.provider.rawValue) 7d: \(formatUsage(summary.week, usd: summary.weekUSD))")
        }
        print(String(format: "Scan time: %.3f s", Date.now.timeIntervalSince(start)))
    } catch {
        print("Usage scan failed: \(error.localizedDescription)")
        exit(EXIT_FAILURE)
    }
} else {
    NSApplication.shared.run()
}

func formatUsage(_ counts: TokenCounts, usd: Double?) -> String {
    let cost = usd.map { String(format: "$%.2f", $0) } ?? "—"
    return "input \(counts.input), output \(counts.output), cache read \(counts.cacheRead), cache write \(counts.cacheWrite); \(cost)"
}
