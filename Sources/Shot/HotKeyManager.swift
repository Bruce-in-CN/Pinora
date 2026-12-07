import Carbon.HIToolbox

struct HotKey: Hashable {
    let keyCode: UInt32
    /// Carbon modifier mask (cmdKey, optionKey, shiftKey, controlKey).
    let modifiers: UInt32
}

/// Global hot keys via Carbon `RegisterEventHotKey`. No Accessibility / Input Monitoring permission needed.
@MainActor
final class HotKeyManager {
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    private static let signature: OSType = 0x5348_4F54 // 'SHOT'

    @discardableResult
    func register(_ hotKey: HotKey, action: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()

        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotKey.keyCode,
            hotKey.modifiers,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        handlers[id] = action
        return true
    }

    func unregisterAll() {
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard err == noErr, hkID.signature == HotKeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = hkID.id
            // Carbon delivers application-target events on the main thread.
            MainActor.assumeIsolated {
                Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue().fire(id: id)
            }
            return noErr
        }, 1, &spec, userData, &eventHandler)
    }
}
