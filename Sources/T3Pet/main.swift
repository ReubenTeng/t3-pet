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
} else {
    NSApplication.shared.run()
}
