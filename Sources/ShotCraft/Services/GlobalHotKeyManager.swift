import Carbon
import Foundation

final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    enum Action: UInt32 {
        case fullScreenCapture = 1
        case regionCapture = 2
        case windowCapture = 3
    }

    var onAction: ((Action) -> Void)?
    private var escapeHandler: (() -> Void)?
    private var escapeHotKeyRef: EventHotKeyRef?
    private let escapeHotKeyIDValue: UInt32 = 99

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private let signature: OSType = 0x53484352 // 'SHCR'

    private init() {}

    func registerDefaultHotKeys() {
        unregisterAll()
        installEventHandlerIfNeeded()

        let modifiers: UInt32 = UInt32(controlKey | shiftKey)
        register(keyCode: UInt32(kVK_ANSI_3), modifiers: modifiers, action: .fullScreenCapture)
        register(keyCode: UInt32(kVK_ANSI_4), modifiers: modifiers, action: .regionCapture)
        register(keyCode: UInt32(kVK_ANSI_5), modifiers: modifiers, action: .windowCapture)
    }

    func unregisterAll() {
        unregisterEscapeHotKey()
        for ref in hotKeyRefs {
            if let ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
    }

    func registerEscapeHotKey(handler: @escaping () -> Void) {
        unregisterEscapeHotKey()
        installEventHandlerIfNeeded()
        escapeHandler = handler
        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: escapeHotKeyIDValue)
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr, let hotKeyRef {
            escapeHotKeyRef = hotKeyRef
        }
    }

    func unregisterEscapeHotKey() {
        escapeHandler = nil
        if let ref = escapeHotKeyRef {
            UnregisterEventHotKey(ref)
            escapeHotKeyRef = nil
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                guard hotKeyID.signature == manager.signature else {
                    return noErr
                }

                if hotKeyID.id == manager.escapeHotKeyIDValue {
                    DispatchQueue.main.async {
                        manager.escapeHandler?()
                    }
                    return noErr
                }

                guard let action = Action(rawValue: hotKeyID.id) else {
                    return noErr
                }

                DispatchQueue.main.async {
                    manager.onAction?(action)
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: Action) {
        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: action.rawValue)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr, let hotKeyRef {
            hotKeyRefs.append(hotKeyRef)
        }
    }
}
