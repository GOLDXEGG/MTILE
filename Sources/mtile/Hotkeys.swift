import Carbon

/// Registers global hotkeys via Carbon (no accessibility tap needed).
final class HotkeyManager {
    private var handlers: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    // Carbon modifier masks.
    static let cmd = UInt32(cmdKey)
    static let option = UInt32(optionKey)
    static let control = UInt32(controlKey)
    static let shift = UInt32(shiftKey)

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hkID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hkID)
                manager.handlers[hkID.id]?()
                return noErr
            },
            1, &spec, selfPtr, &eventHandler
        )
    }

    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        let id = nextID
        nextID += 1
        handlers[id] = handler
        let hkID = EventHotKeyID(signature: OSType(0x4D544C45), id: id) // 'MTLE'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status != noErr {
            // Usually another app already owns this key combination.
            handlers[id] = nil
            log("could not register hotkey (key code \(keyCode), modifiers \(modifiers)): OSStatus \(status) — is another app using it?")
        }
    }
}

// Carbon virtual key codes for the keys we bind.
enum Key {
    static let r: UInt32 = 0x0F
    static let space: UInt32 = 0x31
    static let h: UInt32 = 0x04
    static let l: UInt32 = 0x25
    static let g: UInt32 = 0x05
    static let e: UInt32 = 0x0E
    static let f: UInt32 = 0x03
    static let j: UInt32 = 0x26
    static let k: UInt32 = 0x28
    static let p: UInt32 = 0x23
    static let ret: UInt32 = 0x24
    static let num1: UInt32 = 0x12
    static let num2: UInt32 = 0x13
    static let num3: UInt32 = 0x14
}
