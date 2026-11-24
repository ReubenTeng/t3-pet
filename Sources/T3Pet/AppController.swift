import AppKit
import OSLog
import SwiftUI
import T3PetCore
import UserNotifications

struct AppPaths {
    let home: URL
    let fixture: URL?
    var data: URL { home.appendingPathComponent(".t3/userdata") }
    var support: URL { home.appendingPathComponent("Library/Application Support/T3Pet") }
    var userPets: URL { support.appendingPathComponent("pets") }
    var sessions: URL { home.appendingPathComponent(".codex/sessions") }
    var database: URL { fixture ?? data.appendingPathComponent("statev2.sqlite") }

    func stateSource() -> T3StateSource {
        T3StateSource(userDataDir: data, database: fixture) {
            if let fixture {
                let runtime = fixture.deletingLastPathComponent().appendingPathComponent("server-runtime.json")
                guard let bytes = try? Data(contentsOf: runtime),
                      let values = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
                      let pid = values["pid"] as? Int32 else { return [] }
                return [pid]
            }
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.t3tools.t3code").map(\.processIdentifier)
        }
    }
}

private actor PollWorker {
    let paths: AppPaths
    let library: PetLibrary
    let state: T3StateSource
    private var userAssets: [URL: Date]?

    init(paths: AppPaths, library: PetLibrary) {
        self.paths = paths
        self.library = library
        state = paths.stateSource()
    }

    func readState() -> PetSnapshot { state.read(now: .now) }

    func reloadPetsIfChanged() -> (pets: [Pet], issues: [PetLoadIssue])? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = FileManager.default.enumerator(at: paths.userPets, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        var assets: [URL: Date] = [:]
        while let file = files?.nextObject() as? URL {
            assets[file] = (try? file.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
        }
        defer { userAssets = assets }
        return assets == userAssets ? nil : library.reload()
    }
}

private actor UsageWorker {
    let paths: AppPaths
    private var scanner: UsageScanner?

    init(paths: AppPaths) { self.paths = paths }

    func scanUsage() throws -> [UsageSummary] {
        if scanner == nil {
            let pricing = try Pricing(ratesFile: paths.data.appendingPathComponent("usage-model-rates.json"))
            scanner = UsageScanner(claudeRoot: paths.home.appendingPathComponent(".claude/projects"), codexRoot: paths.sessions,
                                   cacheFile: paths.support.appendingPathComponent("usage-cache.json"), pricing: pricing)
        }
        return try scanner?.scan(now: .now) ?? []
    }

    func readCodexLimits() -> LimitStatus { CodexLimits.latest(sessionsRoot: paths.sessions, now: .now) }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var snapshot = StateRules.snapshot(rows: [], now: .now, source: .ok)
    @Published private(set) var usage: [UsageSummary] = []
    @Published private(set) var usageUnavailable = false
    @Published private(set) var limits: [Provider: LimitStatus] = [:]
    @Published private(set) var currentPet: Pet?

    var warning: Bool {
        limits.values.contains { status in
            if case .ok(let windows, _) = status { return windows.contains { $0.usedPercent >= 90 } }
            return false
        }
    }

    private(set) var pets: [Pet] = []
    private(set) var issues: [PetLoadIssue] = []
    private let paths: AppPaths
    private let worker: PollWorker
    private let usageWorker: UsageWorker
    private let claude: ClaudeLimits?
    private let log = Logger(subsystem: "dev.t3pet.T3Pet", category: "App")
    private let panel = PetPanel()
    private lazy var tray = TrayPanel()
    private var hoverTimer: Timer?
    private var menu: MenuBarController?
    private var hotkey: Hotkey?
    private var timers: [Timer] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var wal: DispatchSourceFileSystemObject?
    private var walDebounce: DispatchWorkItem?
    private var stateInFlight = false
    private var usageInFlight = false
    private var codexInFlight = false
    private var claudeInFlight = false

    init(paths: AppPaths, noClaude: Bool) {
        self.paths = paths
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("T3Pet_T3Pet.bundle")
        let resources = bundled.flatMap { Bundle(url: $0) } ?? .module
        let builtIn = resources.resourceURL ?? paths.support
        worker = PollWorker(paths: paths, library: PetLibrary(builtInDir: builtIn.appendingPathComponent("Pets"), userDir: paths.userPets))
        usageWorker = UsageWorker(paths: paths)
        claude = noClaude ? nil : ClaudeLimits()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = MenuBarController(controller: self)
        hotkey = Hotkey { [weak self] in self?.toggleVisibility() }
        UNUserNotificationCenter.current().delegate = self
        panel.onClick = { [weak self] in self?.openTray() }
        panel.onHover = { [weak self] overPet in self?.scheduleTray(overPet: overPet) }
        panel.onContextMenu = { [weak self] event in
            guard let self, let menu else { return }
            NSMenu.popUpContextMenu(menu.makeMenu(includeQuit: false), with: event, for: panel.petView)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] in self?.panel.petView.updateMotion() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.panel.place(saved: Settings.origin) }
        panel.petView.updateMotion()
        if claude == nil { limits[.claude] = .noData("Disabled for this run") }
        reloadPets()
        if !Settings.hidden { startPolling() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopPolling()
        tray.dismiss()
        hotkey?.stop()
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor @Sendable () -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, observer))
    }

    func toggleVisibility() {
        Settings.hidden.toggle()
        if Settings.hidden {
            stopPolling()
            panel.hide()
            tray.dismiss()
        } else {
            reloadPets()
            if currentPet != nil { panel.show() }
            startPolling()
        }
    }

    func choosePet(_ id: String) {
        tray.dismiss()
        Settings.petID = id
        applyPet()
    }

    func chooseSize(_ size: Settings.PetSize) {
        tray.dismiss()
        Settings.petSize = size
        if let currentPet { panel.resize(for: currentPet) }
    }

    func toggleNotifications() {
        Settings.notifyNeedsInput.toggle()
        guard Settings.notifyNeedsInput else { return }
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                log.error("Could not request notifications: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let threadID = response.notification.request.content.userInfo["threadId"] as? String else { return }
        await ThreadOpener.open(threadId: threadID)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    private func notifyNewRequests(in next: PetSnapshot) {
        guard Settings.notifyNeedsInput, next.source == .ok else { return }
        let previous = Set(snapshot.threads.filter { $0.state == .needsInput }.map(\.id))
        for thread in next.threads where thread.state == .needsInput && !previous.contains(thread.id) {
            let content = UNMutableNotificationContent()
            content.title = "\(thread.title) needs your input"
            content.sound = .default
            content.userInfo = ["threadId": thread.id]
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            Task {
                do {
                    try await UNUserNotificationCenter.current().add(request)
                } catch {
                    log.error("Could not post notification: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func scheduleTray(overPet: Bool) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard overPet, !tray.isVisible else { return }
        let timer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.openTray() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func openTray() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        tray.show(nextTo: panel, content: LiveTrayContent(controller: self) { [weak self] id in
            self?.tray.dismiss()
            ThreadOpener.open(threadId: id)
        })
    }

    func openPetsFolder() {
        do {
            try FileManager.default.createDirectory(at: paths.userPets, withIntermediateDirectories: true)
            NSWorkspace.shared.open(paths.userPets)
        } catch {
            log.error("Could not open the pets folder: \(error.localizedDescription, privacy: .public)")
        }
    }

    var canRetryClaude: Bool { claude != nil && !Settings.hidden }

    func retryClaude() {
        guard canRetryClaude, let claude else { return }
        Task {
            await claude.retry()
            pollClaude()
        }
    }

    private func reloadPets() {
        Task {
            guard let loaded = await worker.reloadPetsIfChanged() else { return }
            pets = loaded.pets
            issues = loaded.issues
            for issue in issues { log.warning("Skipped \(issue.folder.lastPathComponent, privacy: .public): \(issue.reason, privacy: .public)") }
            applyPet()
        }
    }

    private func applyPet() {
        currentPet = pets.first { $0.manifest.id == Settings.petID } ?? pets.first
        guard let currentPet else {
            panel.hide()
            return
        }
        panel.resize(for: currentPet)
        panel.petView.setPet(currentPet)
        if !Settings.hidden { panel.show() }
    }

    private func startPolling() {
        pollState()
        pollUsage()
        pollCodex()
        pollClaude()
        attachWAL()
        repeatEvery(1) { [weak self] in
            self?.pollState()
            self?.attachWAL()
            self?.reloadPets()
        }
        repeatEvery(60) { [weak self] in self?.pollUsage(); self?.pollCodex() }
        repeatEvery(300) { [weak self] in self?.pollClaude() }
    }

    private func repeatEvery(_ interval: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { action() }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func stopPolling() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        walDebounce?.cancel()
        walDebounce = nil
        wal?.cancel()
        wal = nil
    }

    private func attachWAL() {
        guard wal == nil else { return }
        let descriptor = Darwin.open(paths.database.path + "-wal", O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
        source.setCancelHandler { Darwin.close(descriptor) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let wal = self.wal else { return }
                if !wal.data.intersection([.delete, .rename, .revoke]).isEmpty {
                    wal.cancel()
                    self.wal = nil
                }
                self.walDebounce?.cancel()
                let poll = DispatchWorkItem { [weak self] in self?.pollState() }
                self.walDebounce = poll
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200), execute: poll)
            }
        }
        wal = source
        source.resume()
    }

    private func pollState() {
        guard !Settings.hidden, !stateInFlight else { return }
        stateInFlight = true
        Task {
            let next = await worker.readState()
            stateInFlight = false
            guard !Settings.hidden, next != snapshot else { return }
            notifyNewRequests(in: next)
            snapshot = next
            updatePetState()
        }
    }

    private func pollUsage() {
        guard !usageInFlight else { return }
        usageInFlight = true
        Task {
            defer { usageInFlight = false }
            do {
                let result = try await usageWorker.scanUsage()
                if result != usage { usage = result }
                if usageUnavailable { usageUnavailable = false }
            } catch {
                if !usageUnavailable { usageUnavailable = true }
                log.error("Usage scan failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func pollCodex() {
        guard !codexInFlight else { return }
        codexInFlight = true
        Task {
            let result = await usageWorker.readCodexLimits()
            codexInFlight = false
            setLimits(result, for: .codex)
        }
    }

    private func pollClaude() {
        guard !Settings.hidden, !claudeInFlight, let claude else { return }
        claudeInFlight = true
        Task {
            let result = await claude.fetch(now: .now)
            claudeInFlight = false
            setLimits(result, for: .claude)
        }
    }

    private func setLimits(_ status: LimitStatus, for provider: Provider) {
        guard limits[provider] != status else { return }
        limits[provider] = status
        updatePetState()
    }

    private func updatePetState() {
        panel.petView.setState(snapshot.petState, needsInputCount: snapshot.needsInputCount, warning: warning)
    }
}

private struct LiveTrayContent: View {
    @ObservedObject var controller: AppController
    let openThread: (String) -> Void

    var body: some View {
        TrayView(snapshot: controller.snapshot, usage: controller.usage, limits: controller.limits,
                 usageUnavailable: controller.usageUnavailable, openThread: openThread)
    }
}
