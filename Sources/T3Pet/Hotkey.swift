import Carbon

@MainActor
final class Hotkey {
    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(target, { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotkey.action() }
            return noErr
        }, 1, &event, context, &handler)
        guard installed == noErr else { return }
        let id = EventHotKeyID(signature: 0x54335054, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(optionKey | shiftKey), id, target, 0, &key)
        if status != noErr { NSLog("T3 Pet: could not register the hotkey (%d)", status) }
    }

    func stop() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
    }
}
