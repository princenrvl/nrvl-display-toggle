// Global keyboard shortcuts. Carbon hotkeys need no Accessibility permission.
import Carbon.HIToolbox
import Foundation

final class Hotkeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [String] = []
    private var registered: [String: Shortcut] = [:]
    private let onPress: (String) -> Void
    /// Actions whose shortcut another app already owns.
    private(set) var failed: Set<String> = []

    init(onPress: @escaping (String) -> Void) {
        self.onPress = onPress
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(userData!).takeUnretainedValue()
            let index = Int(hotKey.id)
            DispatchQueue.main.async {
                if hotkeys.actions.indices.contains(index) { hotkeys.onPress(hotkeys.actions[index]) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// True while the shortcut recorder listens, so nothing re-registers under it.
    private(set) var paused = false

    func pause() {
        unregisterAll()
        paused = true
    }

    func resume() {
        paused = false
    }

    /// Registers exactly these shortcuts, replacing the previous set; does nothing if nothing changed.
    func register(_ shortcuts: [String: Shortcut]) {
        guard !paused, shortcuts != registered else { return }
        unregisterAll()
        registered = shortcuts
        for (action, shortcut) in shortcuts.sorted(by: { $0.key < $1.key }) {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4E52_564C), id: UInt32(actions.count)) // "NRVL"
            actions.append(action)
            if RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
            } else {
                failed.insert(action)
            }
        }
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = []
        failed = []
        registered = [:]
    }
}
