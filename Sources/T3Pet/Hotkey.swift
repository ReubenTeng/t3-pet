import Carbon

@MainActor
final class Hotkey {
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private let togglePet: () -> Void
    private let openNextWaitingThread: () -> Void

    init(togglePet: @escaping () -> Void, openNextWaitingThread: @escaping () -> Void) {
        self.togglePet = togglePet
        self.openNextWaitingThread = openNextWaitingThread
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(target, { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            guard GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed) == noErr,
                  pressed.signature == 0x54335054 else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            let id = pressed.id
            return MainActor.assumeIsolated {
                switch id {
                case 1: hotkey.togglePet()
                case 2: hotkey.openNextWaitingThread()
                default: return OSStatus(eventNotHandledErr)
                }
                return noErr
            }
        }, 1, &event, context, &handler)
        guard installed == noErr else { return }
        for (code, identifier) in [(kVK_ANSI_P, 1), (kVK_ANSI_O, 2)] {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x54335054, id: UInt32(identifier))
            let status = RegisterEventHotKey(UInt32(code), UInt32(optionKey | shiftKey), id, target, 0, &key)
            if status == noErr, let key { keys.append(key) }
            else { NSLog("T3 Pet: could not register hotkey %d (%d)", identifier, status) }
        }
    }

    func stop() {
        for key in keys { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        keys.removeAll()
        handler = nil
    }
}
