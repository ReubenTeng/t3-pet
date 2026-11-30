import AppKit
import ServiceManagement
import T3PetCore

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let controller: AppController

    init(controller: AppController) {
        self.controller = controller
        super.init()
        item.button?.image = NSImage(systemSymbolName: "pawprint", accessibilityDescription: "T3 Pet")
        item.button?.toolTip = "T3 Pet"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, includeQuit: true) }

    func makeMenu(includeQuit: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        fill(menu, includeQuit: includeQuit)
        return menu
    }

    private func fill(_ menu: NSMenu, includeQuit: Bool) {
        menu.removeAllItems()
        menu.addItem(makeItem(Settings.hidden ? "Show Pet" : "Hide Pet", #selector(togglePet)))
        let nextWaitingThread = makeItem("Open Next Waiting Thread", #selector(openNextWaitingThread), key: "o")
        nextWaitingThread.keyEquivalentModifierMask = [.option, .shift]
        nextWaitingThread.isEnabled = Settings.hidden || controller.snapshot.needsInputCount > 0
        menu.addItem(nextWaitingThread)

        let pets = NSMenu()
        pets.autoenablesItems = false
        for pet in controller.pets.sorted(by: { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }) {
            let choice = makeItem(pet.manifest.name, #selector(selectPet(_:)))
            choice.representedObject = pet.manifest.id
            choice.state = controller.currentPet?.manifest.id == pet.manifest.id ? .on : .off
            pets.addItem(choice)
        }
        if !controller.issues.isEmpty && !pets.items.isEmpty { pets.addItem(.separator()) }
        for issue in controller.issues {
            let invalid = makeItem(issue.folder.lastPathComponent, nil)
            invalid.isEnabled = false
            invalid.toolTip = issue.reason
            pets.addItem(invalid)
        }
        let choose = makeItem("Choose Pet", nil)
        choose.submenu = pets
        choose.isEnabled = !pets.items.isEmpty
        menu.addItem(choose)

        let sizes = NSMenu()
        for size in Settings.PetSize.allCases {
            let choice = makeItem(size.rawValue.capitalized, #selector(selectSize(_:)))
            choice.representedObject = size.rawValue
            choice.state = Settings.petSize == size ? .on : .off
            sizes.addItem(choice)
        }
        let size = makeItem("Pet Size", nil)
        size.submenu = sizes
        menu.addItem(size)
        let wander = makeItem("Wander", #selector(toggleWander))
        wander.state = Settings.wander ? .on : .off
        menu.addItem(wander)
        let visits = makeItem("Friend Visits", #selector(toggleFriendVisits))
        visits.state = Settings.friendVisits ? .on : .off
        visits.isEnabled = Settings.wander
        menu.addItem(visits)
        if !includeQuit {
            let friends = NSMenu()
            friends.autoenablesItems = false
            let hasFriend = controller.currentPet.map { current in
                controller.pets.contains { $0.manifest.id != current.manifest.id }
            } ?? false
            let surprise = makeItem("Surprise Me", #selector(callFriend(_:)))
            surprise.isEnabled = hasFriend
            friends.addItem(surprise)
            friends.addItem(.separator())
            for (title, scene) in [("Chase", FriendScene.chase), ("Fight", .fight),
                                   ("Dance-Off", .dance), ("High-Five", .highFive)] {
                let choice = makeItem(title, #selector(callFriend(_:)))
                choice.representedObject = scene
                choice.isEnabled = hasFriend
                friends.addItem(choice)
            }
            let callFriend = makeItem("Call a Friend", nil)
            callFriend.submenu = friends
            menu.addItem(callFriend)
        }
        menu.addItem(.separator())

        let notify = makeItem("Notify When Input Needed", #selector(toggleNotifications))
        notify.isEnabled = controller.canNotify
        notify.state = controller.canNotify && Settings.notifyNeedsInput ? .on : .off
        menu.addItem(notify)
        let limitNotifications = makeItem("Notify When Limits Are High", #selector(toggleLimitNotifications))
        limitNotifications.isEnabled = controller.canNotify
        limitNotifications.state = controller.canNotify && Settings.notifyHighLimits ? .on : .off
        menu.addItem(limitNotifications)
        let finishNotifications = makeItem("Notify When Runs Finish", #selector(toggleFinishNotifications))
        finishNotifications.isEnabled = controller.canNotify
        finishNotifications.state = controller.canNotify && Settings.notifyRunsFinish ? .on : .off
        menu.addItem(finishNotifications)
        let retry = makeItem("Retry Claude Usage", #selector(retryClaude))
        retry.isEnabled = controller.canRetryClaude
        menu.addItem(retry)
        menu.addItem(makeItem("Refresh Codex Limits", #selector(refreshCodexLimits)))
        menu.addItem(makeItem("Open Pets Folder", #selector(openPets)))

        let login = makeItem("Launch at Login", #selector(toggleLogin))
        let status = SMAppService.mainApp.status
        login.state = status == .enabled || status == .requiresApproval ? .on : .off
        menu.addItem(login)
        if includeQuit {
            menu.addItem(.separator())
            menu.addItem(makeItem("Quit T3 Pet", #selector(quit), key: "q"))
        }
    }

    private func makeItem(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let choice = NSMenuItem(title: title, action: action, keyEquivalent: key)
        choice.target = self
        return choice
    }

    @objc private func togglePet() { controller.toggleVisibility() }
    @objc private func toggleWander() { controller.toggleWander() }
    @objc private func toggleFriendVisits() { controller.toggleFriendVisits() }
    @objc private func callFriend(_ sender: NSMenuItem) { controller.callFriend(scene: sender.representedObject as? FriendScene) }
    @objc private func openNextWaitingThread() { controller.openNextWaitingThread() }
    @objc private func toggleNotifications() { controller.toggleNotifications() }
    @objc private func toggleLimitNotifications() { controller.toggleLimitNotifications() }
    @objc private func toggleFinishNotifications() { controller.toggleFinishNotifications() }
    @objc private func refreshCodexLimits() { controller.refreshCodexLimits() }
    @objc private func retryClaude() { controller.retryClaude() }
    @objc private func openPets() { controller.openPetsFolder() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func selectPet(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { controller.choosePet(id) }
    }

    @objc private func selectSize(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let size = Settings.PetSize(rawValue: raw) {
            controller.chooseSize(size)
        }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("T3 Pet: could not change Launch at Login: %@", error.localizedDescription)
        }
    }
}
