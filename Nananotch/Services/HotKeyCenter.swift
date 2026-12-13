import AppKit
import Carbon.HIToolbox

/// A key and the modifiers held with it.
struct Shortcut: Equatable {
    /// A virtual key code, such as `kVK_Tab`.
    var keyCode: Int
    /// Carbon modifier flags, such as `optionKey`.
    var modifiers: Int

    /// ⌥Tab. One key along from the app switcher, and unused on a stock Mac.
    static let switchSessions = Shortcut(keyCode: kVK_Tab, modifiers: optionKey)

    func adding(_ modifier: Int) -> Shortcut {
        Shortcut(keyCode: keyCode, modifiers: modifiers | modifier)
    }

    func with(keyCode: Int) -> Shortcut {
        Shortcut(keyCode: keyCode, modifiers: modifiers)
    }

    /// The keys to show for it, modifiers first: ["⌥", "Tab"].
    var keycaps: [String] {
        var caps: [String] = []
        if modifiers & controlKey != 0 { caps.append("⌃") }
        if modifiers & optionKey != 0 { caps.append("⌥") }
        if modifiers & shiftKey != 0 { caps.append("⇧") }
        if modifiers & cmdKey != 0 { caps.append("⌘") }
        switch keyCode {
        case kVK_Tab: caps.append("Tab")
        case kVK_Escape: caps.append("Esc")
        case kVK_Space: caps.append("Space")
        default: caps.append("Key \(keyCode)")
        }
        return caps
    }
}

/// Registers keyboard shortcuts that work whichever app is in front.
///
/// This is the system's own hot key service. It hears only the shortcuts
/// registered here, never other typing, so it needs no permission from the
/// person using the Mac.
final class HotKeyCenter {
    typealias Registration = UInt32

    private var handler: EventHandlerRef?
    private var hotKeys: [Registration: EventHotKeyRef] = [:]
    private var actions: [Registration: () -> Void] = [:]
    private var nextID: Registration = 1
    private static let signature: OSType = 0x4E41_4E41 // "NANA"

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let this = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard status == noErr else { return status }
            Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue().actions[pressed.id]?()
            return noErr
        }, 1, &spec, this, &handler)
    }

    deinit {
        for reference in hotKeys.values { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }

    /// Registers a shortcut. Returns nil when the system won't grant it.
    func register(_ shortcut: Shortcut, action: @escaping () -> Void) -> Registration? {
        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return nil }
        hotKeys[id] = reference
        actions[id] = action
        return id
    }

    func unregister(_ id: Registration?) {
        guard let id, let reference = hotKeys.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(reference)
        actions[id] = nil
    }
}
