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
    var geminiLogs: URL { home.appendingPathComponent(".gemini/tmp") }
    var database: URL { fixture ?? data.appendingPathComponent("statev2.sqlite") }

    func stateSource() -> T3StateSource {
        T3StateSource(userDataDir: fixture?.deletingLastPathComponent() ?? data, database: fixture) {
            guard fixture == nil else { return [] }
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.t3tools.t3code").map(\.processIdentifier)
        }
    }
}

private actor PollWorker {
    let library: PetLibrary
    let state: T3StateSource

    init(paths: AppPaths, library: PetLibrary) {
        self.library = library
        state = paths.stateSource()
    }

    func readState() -> PetSnapshot { state.read(now: .now) }

    func reloadPets() -> (pets: [Pet], issues: [PetLoadIssue]) { library.reload() }
}

actor UsageWorker {
    let paths: AppPaths
    private var threadRevision: (db: FileStamp, wal: FileStamp?)?
    private var threadUsage: ThreadUsage?
    private var contextWarnings: [String: Int] = [:]
    private lazy var scanner = UsageScanner(claudeRoot: paths.home.appendingPathComponent(".claude/projects"),
                                            codexRoot: paths.sessions, geminiRoot: paths.geminiLogs,
                                            cacheFile: paths.support.appendingPathComponent("usage-cache.json"),
                                            ratesFile: paths.data.appendingPathComponent("usage-model-rates.json"))

    init(paths: AppPaths) { self.paths = paths }

    func read() -> (usage: Result<[UsageSummary], Error>, providers: [ProviderRow], limits: LimitStatus,
                    threads: TrayThreadUsage) {
        let now = Date.now
        let threads = readThreads(now: now)
        let files = recentJSONLFiles(in: paths.sessions, now: now)
        let providers = ActiveProviders.read(settingsFile: paths.data.appendingPathComponent("settings.json"))
            ?? ActiveProviders.fallback
        let usage = Result {
            try scanner.scan(now: now, codexFiles: files, t3Usage: t3Usage(providers, now: now))
        }
        return (usage, providers, CodexLimits.latest(files: files, now: now), threads)
    }

    private func readThreads(now: Date) -> TrayThreadUsage {
        let since = scanner.weekStart(now: now)
        refreshThreadUsage(since: since)
        return TrayThreadUsage(costs: threadUsage?.totals.compactMapValues(\.usd) ?? [:],
                               topCost: threadUsage?.topCost(since: since) ?? [], contextWarnings: contextWarnings)
    }

    private func refreshThreadUsage(since: Date) {
        let path = paths.database.path
        guard let db = FileStamp(path) else {
            threadUsage = nil
            contextWarnings = [:]
            threadRevision = nil
            return
        }
        let wal = FileStamp(path + "-wal")
        guard threadRevision?.db != db || threadRevision?.wal != wal else { return }
        let log = Logger(subsystem: "dev.t3pet.T3Pet", category: "usage")
        do {
            let usage = try T3TurnUsage.byThread(database: paths.database, since: since, pricing: scanner.pricing())
            let warnings = try ProviderThreadContext.readWarnings(database: paths.database)
            threadUsage = usage
            contextWarnings = warnings
            threadRevision = (db, wal)
        } catch {
            log.error("Thread usage read failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Providers such as Antigravity keep no local usage log. T3 Code records their token counts for each turn.
    private func t3Usage(_ providers: [ProviderRow], now: Date) -> [Provider: [Date: [String: TokenCounts]]] {
        ActiveProviders.t3Usage(for: providers, database: paths.database, since: scanner.weekStart(now: now)) { row, error in
            Logger(subsystem: "dev.t3pet.T3Pet", category: "usage")
                .error("Usage read failed for \(row.instanceId, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var snapshot = StateRules.snapshot(rows: [], now: .now, source: .ok)
    @Published private(set) var usage: [UsageSummary] = []
    @Published private(set) var providers: [ProviderRow] = ActiveProviders.fallback
    @Published private(set) var threadUsage = TrayThreadUsage()
    @Published private(set) var usageUnavailable = false
    @Published private(set) var limits: [Provider: LimitStatus] = [:]
    @Published private(set) var currentPet: Pet?

    var warning: Bool {
        let now = Date.now
        return limits.values.contains { status in
            if case .ok(let windows, _) = status { return windows.contains { $0.usedPercent >= 90 && $0.isActive(at: now) } }
            return false
        }
    }

    var canNotify: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    private(set) var pets: [Pet] = []
    private(set) var issues: [PetLoadIssue] = []
    private let paths: AppPaths
    private let worker: PollWorker
    private let usageWorker: UsageWorker
    private let claude: ClaudeLimits?
    private let log = Logger(subsystem: "dev.t3pet.T3Pet", category: "App")
    private let panel = PetPanel()
    private lazy var tray = TrayPanel()
    private lazy var notifications: UNUserNotificationCenter? = canNotify ? .current() : nil
    private var pollNotifications = PollNotificationHistory()
    private var limitWarnings: [Provider: [String: LimitWarningPeriod]] = [:]
    private var hoverTimer: Timer?
    private var menu: MenuBarController?
    private var hotkey: Hotkey?
    private var timers: [Timer] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var wal: DispatchSourceFileSystemObject?
    private var walDebounce: DispatchWorkItem?
    private var petWatches: [DispatchSourceFileSystemObject] = []
    private var petsDebounce: DispatchWorkItem?
    private var statePoll: Task<Void, Never>?
    private var usageInFlight = false
    private var claudeInFlight = false

    init(paths: AppPaths, noClaude: Bool) {
        self.paths = paths
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("T3Pet_T3Pet.bundle")
        let resources = bundled.flatMap { Bundle(url: $0) } ?? .module
        let builtIn = resources.resourceURL ?? paths.support
        worker = PollWorker(paths: paths, library: PetLibrary(builtInDir: builtIn.appendingPathComponent("Pets"), userDir: paths.userPets))
        usageWorker = UsageWorker(paths: paths)
        claude = noClaude ? nil : ClaudeLimits()
        super.init()
        panel.wanderer.effectsURL = resources.url(forResource: "FriendEffects", withExtension: "png")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = MenuBarController(controller: self)
        hotkey = Hotkey(togglePet: { [weak self] in self?.toggleVisibility() },
                        openNextWaitingThread: { [weak self] in self?.openNextWaitingThread() })
        notifications?.delegate = self
        panel.onClick = { [weak self] in self?.toggleTray() }
        panel.onHover = { [weak self] overPet in self?.scheduleTray(overPet: overPet) }
        panel.onContextMenu = { [weak self] event in
            guard let self, let menu else { return }
            cancelHoverTimer()
            NSMenu.popUpContextMenu(menu.makeMenu(includeQuit: false), with: event, for: panel.petView)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] in
            self?.panel.petView.updateMotion()
            self?.panel.wanderer.updateMotion()
        }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.panel.wanderer.checkFrontWindow() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.panel.wanderer.checkFrontWindow() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.panel.screenParametersChanged() }
        let friendObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.t3pet.T3Pet.callFriend"), object: nil, queue: .main
        ) { [weak self] notification in
            let sceneName = notification.object as? String
            MainActor.assumeIsolated { self?.handleCallFriendNotification(sceneName) }
        }
        observers.append((DistributedNotificationCenter.default(), friendObserver))
        panel.petView.updateMotion()
        if claude == nil { limits[.claude] = .noData("Disabled for this run") }
        reloadPets()
        if !Settings.hidden { startPolling() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopPolling()
        tray.dismiss()
        panel.wanderer.stop()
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

    func openNextWaitingThread() {
        if Settings.hidden {
            Task {
                let current = await worker.readState()
                if Settings.hidden { snapshot = current }
                openWaitingThread(in: current)
            }
        } else {
            openWaitingThread(in: snapshot)
        }
    }

    private func openWaitingThread(in current: PetSnapshot) {
        guard let thread = StateRules.nextWaitingThread(in: current.threads) else {
            NSSound.beep()
            return
        }
        tray.dismiss()
        ThreadOpener.open(threadId: thread.id)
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
        panel.wanderer.update()
    }

    func toggleWander() {
        Settings.wander.toggle()
        panel.wanderer.update()
    }

    func toggleFriendVisits() {
        guard Settings.wander else { return }
        Settings.friendVisits.toggle()
        panel.wanderer.update()
    }

    func callFriend(scene: FriendScene?) {
        cancelHoverTimer()
        tray.dismiss()
        panel.performAfterMenu { [weak self] in
            self?.cancelHoverTimer()
            self?.tray.dismiss()
            self?.panel.wanderer.callFriend(scene: scene)
        }
    }

    private func handleCallFriendNotification(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed.lowercased() == "random" || trimmed.lowercased() == "surprise" {
            callFriend(scene: nil)
            return
        }
        guard let scene = FriendScene.parse(trimmed) else {
            panel.wanderer.logFriendDebug("Ignored callFriend notification with unknown scene '\(trimmed)'")
            return
        }
        callFriend(scene: scene)
    }

    func toggleNotifications() {
        guard canNotify else { return }
        Settings.notifyNeedsInput.toggle()
        guard Settings.notifyNeedsInput else { return }
        requestNotifications()
    }

    func toggleLimitNotifications() {
        guard canNotify else { return }
        Settings.notifyHighLimits.toggle()
        guard Settings.notifyHighLimits else { return }
        requestNotifications()
    }

    func toggleFinishNotifications() {
        guard canNotify else { return }
        Settings.notifyRunsFinish.toggle()
        if Settings.notifyRunsFinish { requestNotifications() }
    }

    private func requestNotifications() {
        guard let notifications else { return }
        Task {
            do {
                _ = try await notifications.requestAuthorization(options: [.alert, .sound])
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

    private func postNotification(title: String, threadID: String? = nil, requestAuthorization: Bool = false) {
        guard let notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        if let threadID { content.userInfo = ["threadId": threadID] }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            do {
                if requestAuthorization, try await !notifications.requestAuthorization(options: [.alert, .sound]) { return }
                try await notifications.add(request)
            } catch {
                log.error("Could not post notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func cancelHoverTimer() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    private func scheduleTray(overPet: Bool) {
        cancelHoverTimer()
        guard overPet, !tray.isVisible, !panel.wanderer.isVisitActive else { return }
        let timer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.openTray() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func openTray() {
        cancelHoverTimer()
        tray.show(nextTo: panel, content: LiveTrayContent(controller: self) { [weak self] id in
            self?.tray.dismiss()
            ThreadOpener.open(threadId: id)
        })
    }

    private func toggleTray() {
        cancelHoverTimer()
        if tray.isVisible { tray.dismiss() } else { openTray() }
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
            let loaded = await worker.reloadPets()
            pets = loaded.pets
            panel.wanderer.pets = pets
            issues = loaded.issues
            for issue in issues { log.warning("Skipped \(issue.folder.lastPathComponent, privacy: .public): \(issue.reason, privacy: .public)") }
            applyPet()
        }
    }

    private func watchPets() {
        petWatches.forEach { $0.cancel() }
        petWatches.removeAll()
        let root = paths.userPets
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey]
        let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        let assets = entries?.compactMap { entry -> URL? in
            guard let url = entry as? URL, let values = try? url.resourceValues(forKeys: keys),
                  values.isDirectory == true || values.isRegularFile == true else { return nil }
            return url
        } ?? []
        for url in [root] + assets {
            let descriptor = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
            source.setCancelHandler { Darwin.close(descriptor) }
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.schedulePetsReload() } }
            petWatches.append(source)
            source.resume()
        }
    }

    private func schedulePetsReload() {
        petsDebounce?.cancel()
        let reload = DispatchWorkItem { [weak self] in
            guard let self, !Settings.hidden else { return }
            self.watchPets()
            self.reloadPets()
        }
        petsDebounce = reload
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200), execute: reload)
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
        panel.wanderer.update()
    }

    private func startPolling() {
        pollState()
        pollUsage()
        pollClaude()
        attachWAL()
        watchPets()
        repeatEvery(1) { [weak self] in
            self?.pollState()
            self?.attachWAL()
        }
        repeatEvery(60) { [weak self] in self?.pollUsage() }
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
        statePoll?.cancel()
        statePoll = nil
        pollNotifications.reset()
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        walDebounce?.cancel()
        walDebounce = nil
        wal?.cancel()
        wal = nil
        petsDebounce?.cancel()
        petsDebounce = nil
        petWatches.forEach { $0.cancel() }
        petWatches.removeAll()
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
        guard !Settings.hidden, statePoll == nil else { return }
        statePoll = Task {
            let next = await worker.readState()
            guard !Task.isCancelled else { return }
            statePoll = nil
            guard !Settings.hidden else { return }
            let events = pollNotifications.record(next, notifyNeedsInput: Settings.notifyNeedsInput,
                                                   notifyRunsFinish: Settings.notifyRunsFinish)
            for thread in events.needsInput {
                postNotification(title: "\(thread.title) needs your input", threadID: thread.id)
            }
            for thread in events.finished {
                let outcome = thread.state == .ready ? "Finished" : "Failed"
                postNotification(title: "\(outcome): \(thread.title)", threadID: thread.id)
            }
            if next != snapshot { snapshot = next }
            updatePetState()
        }
    }

    private func pollUsage() {
        guard !usageInFlight else { return }
        usageInFlight = true
        Task {
            defer { usageInFlight = false }
            let result = await usageWorker.read()
            if result.threads != threadUsage { threadUsage = result.threads }
            if result.providers != providers { providers = result.providers }
            do {
                let summaries = try result.usage.get()
                if summaries != usage { usage = summaries }
                if usageUnavailable { usageUnavailable = false }
            } catch {
                if !usageUnavailable { usageUnavailable = true }
                log.error("Usage scan failed: \(error.localizedDescription, privacy: .public)")
            }
            setLimits(result.limits, for: .codex)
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
        if case .ok(let windows, _) = status {
            let now = Date.now
            limitWarnings[provider] = LimitWarningPeriod.retaining(limitWarnings[provider] ?? [:], windows: windows, now: now)
            for window in windows where window.isActive(at: now) {
                let result = LimitWarningPeriod.evaluate(window, previous: limitWarnings[provider]?[window.name],
                                                         enabled: Settings.notifyHighLimits && canNotify)
                limitWarnings[provider, default: [:]][window.name] = result.period
                guard result.shouldNotify else { continue }
                let percent = window.usedPercent.formatted(.number.precision(.fractionLength(0...1)))
                let reset = window.resetsAt.map { date in
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "MMM d, HH:mm"
                    return " Resets \(formatter.string(from: date))."
                } ?? ""
                postNotification(title: "\(provider == .claude ? "Claude" : "Codex") \(window.name.lowercased()) limit at \(percent)%.\(reset)",
                                 requestAuthorization: true)
            }
        }
        guard limits[provider] != status else { return }
        limits[provider] = status
        updatePetState()
    }

    private func updatePetState() {
        panel.setState(snapshot.petState, needsInputCount: snapshot.needsInputCount, warning: warning)
    }
}

private struct LiveTrayContent: View {
    @ObservedObject var controller: AppController
    let openThread: (String) -> Void

    var body: some View {
        TrayView(snapshot: controller.snapshot, usage: controller.usage, providers: controller.providers,
                 limits: controller.limits,
                 usageUnavailable: controller.usageUnavailable, threadUsage: controller.threadUsage, openThread: openThread)
    }
}
