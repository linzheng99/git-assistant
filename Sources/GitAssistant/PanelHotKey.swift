import AppKit
import Carbon.HIToolbox

/// One system registration for the panel, independent of the active application.
@MainActor
final class PanelHotKey {
    nonisolated private static let signature: OSType = 0x47415354 // GAST
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pressed = false
    private let toggle: () -> Void

    init?(_ shortcut:Shortcut, toggle:@escaping () -> Void) {
        self.toggle = toggle
        guard let code = shortcut.keyCode else { return nil }
        var flags = 0
        if shortcut.modifiers.contains(.command) { flags |= cmdKey }
        if shortcut.modifiers.contains(.option) { flags |= optionKey }
        if shortcut.modifiers.contains(.control) { flags |= controlKey }
        if shortcut.modifiers.contains(.shift) { flags |= shiftKey }
        let target = GetApplicationEventTarget()
        let token = EventHotKeyID(signature:Self.signature,id:1)
        guard RegisterEventHotKey(UInt32(code),UInt32(flags),token,target,
                                  OptionBits(kEventHotKeyExclusive),&registration) == noErr else { return nil }
        var events = [kEventHotKeyPressed,kEventHotKeyReleased].map {
            EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
        }
        let result = InstallEventHandler(target,{ _,event,context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    nil,MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr,
                  id.signature == PanelHotKey.signature, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<PanelHotKey>.fromOpaque(context).takeUnretainedValue()
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                guard hotKey.pressed != down else { return }
                hotKey.pressed = down
                if down { hotKey.toggle() }
            }
            return noErr
        },events.count,&events,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard result == noErr else { return nil }
    }

    deinit {
        if let handler { RemoveEventHandler(handler) }
        if let registration { UnregisterEventHotKey(registration) }
    }
}
