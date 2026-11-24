// T3 Code (Beta) 0.1.11 accepts t3code://threads/<environment-id>/<thread-id>.
// openAppLink uses promptLinkAppPath; webLinks.receive forwards it to the renderer's
// /$environmentId/$threadId route. isWebLink only accepts HTTP(S). The local ID
// comes from userdata/environment-id. Verified with open -a and the renderer URL.
import AppKit

@MainActor
enum ThreadOpener {
    static func open(threadId: String) {
        let workspace = NSWorkspace.shared
        let identifier = "com.t3tools.t3code"
        let installed = URL(filePath: "/Applications/T3 Code (Beta).app")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first?.bundleURL
        let app = running ?? (FileManager.default.fileExists(atPath: installed.path)
            ? installed : workspace.urlForApplication(withBundleIdentifier: identifier))
        guard let app else { return }
        let identity = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/userdata/environment-id")
        let environment = (try? String(contentsOf: identity, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = NSWorkspace.OpenConfiguration()
        if let environment, !environment.isEmpty, !threadId.isEmpty, let base = URL(string: "t3code://threads") {
            let url = base.appending(component: environment).appending(component: threadId)
            workspace.open([url], withApplicationAt: app, configuration: configuration)
        } else {
            workspace.openApplication(at: app, configuration: configuration)
        }
    }
}
