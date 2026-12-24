// Everything the user sets, saved in UserDefaults as one JSON value.
import AppKit
import Carbon.HIToolbox
import Combine

struct Shortcut: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    /// The key as AppKit names it (charactersIgnoringModifiers), used for menus and display.
    var key: String

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    var display: String {
        var text = ""
        if carbonModifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        let names: [Int: String] = [NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←",
                                    NSRightArrowFunctionKey: "→", 0x20: "Space", 0x0D: "↩", 0x09: "⇥", 0x7F: "⌫"]
        let scalar = key.unicodeScalars.first.map { Int($0.value) } ?? 0
        return text + (names[scalar] ?? key.uppercased())
    }

    static func make(_ keyCode: Int, _ key: String, shift: Bool = false) -> Shortcut {
        Shortcut(keyCode: UInt32(keyCode), carbonModifiers: UInt32(controlKey | optionKey | cmdKey | (shift ? shiftKey : 0)), key: key)
    }

    static func arrow(_ keyCode: Int, _ functionKey: Int) -> Shortcut {
        make(keyCode, String(Character(UnicodeScalar(functionKey)!)))
    }
}

enum Power: String, Codable, CaseIterable {
    case leave, on, off, handOff
    var label: String {
        switch self {
        case .leave: "Leave as is"
        case .on: "On"
        case .off: "Off"
        case .handOff: "Hand off"
        }
    }
}

struct SceneState: Codable, Equatable {
    var power: Power = .leave
    var brightness: Int? // percent; nil leaves it
}

struct Scene: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var monitors: [String: SceneState] = [:]
}

struct Settings: Codable, Equatable {
    /// Action id → shortcut. Action ids: toggle:<monitor>, handoff:<monitor>, brightness.up/down, volume.up/down, mute, allon, scene:<uuid>.
    var shortcuts: [String: Shortcut] = [:]
    /// Monitor → the input (MCCS 0x60 value) the other computer is on.
    var otherInput: [String: Int] = [:]
    /// Monitor → the input this Mac is on, learned while the monitor shows the Mac.
    var macInput: [String: Int] = [:]
    var scenes: [Scene] = []
    var restoreWindows = false
    /// Monitors (and "global") that already got their default shortcuts, so a shortcut the user cleared stays cleared.
    var seeded: Set<String> = []

    mutating func forget(monitor key: String) {
        shortcuts["toggle:\(key)"] = nil
        shortcuts["handoff:\(key)"] = nil
        otherInput[key] = nil
        macInput[key] = nil
        seeded.remove(key)
        for index in scenes.indices { scenes[index].monitors[key] = nil }
    }
}

let digitKeyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

/// Gives new monitors and first-time users their default shortcuts without touching anything already set.
func seedDefaultShortcuts(_ settings: inout Settings, monitors: [Monitor]) {
    if !settings.seeded.contains("global") {
        settings.seeded.insert("global")
        let defaults: [String: Shortcut] = [
            "brightness.up": .arrow(kVK_UpArrow, NSUpArrowFunctionKey),
            "brightness.down": .arrow(kVK_DownArrow, NSDownArrowFunctionKey),
            "volume.up": .make(kVK_ANSI_Equal, "="),
            "volume.down": .make(kVK_ANSI_Minus, "-"),
            "mute": .make(kVK_ANSI_0, "0"),
        ]
        for (action, shortcut) in defaults where !settings.shortcuts.values.contains(shortcut) {
            settings.shortcuts[action] = shortcut
        }
    }
    for monitor in monitors where !settings.seeded.contains(monitor.key) {
        settings.seeded.insert(monitor.key)
        let taken = Set(settings.shortcuts.values)
        // The first free digit; ⇧ on the same digit hands off.
        guard let index = digitKeyCodes.indices.first(where: { !taken.contains(.make(digitKeyCodes[$0], String($0 + 1))) }) else { continue }
        settings.shortcuts["toggle:\(monitor.key)"] = .make(digitKeyCodes[index], String(index + 1))
        let handOff = Shortcut.make(digitKeyCodes[index], String(index + 1), shift: true)
        if !taken.contains(handOff) { settings.shortcuts["handoff:\(monitor.key)"] = handOff }
    }
}

final class Store: ObservableObject {
    static let shared = Store()

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue, let data = try? JSONEncoder().encode(settings) else { return }
            UserDefaults.standard.set(data, forKey: "settings")
        }
    }
    /// Kept current by the app delegate so Settings can list them.
    @Published var monitors: [Monitor] = []

    init() {
        let data = UserDefaults.standard.data(forKey: "settings")
        settings = data.flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    /// Monitors sent to the other computer by Hand Off, so bringing them back also switches the input back.
    /// Saved because an update restarts the app while a monitor may be handed off.
    var handedOff: Set<CGDirectDisplayID> {
        get { Set((UserDefaults.standard.array(forKey: "handedOff") as? [Int] ?? []).compactMap(CGDirectDisplayID.init(exactly:))) }
        set { UserDefaults.standard.set(newValue.map(Int.init), forKey: "handedOff") }
    }

    /// A detached monitor has no NSScreen, so its ID and name are remembered here.
    var known: [CGDirectDisplayID: String] {
        get {
            let stored = UserDefaults.standard.dictionary(forKey: "knownMonitors") as? [String: String] ?? [:]
            return stored.reduce(into: [:]) { result, pair in
                if let id = CGDirectDisplayID(pair.key) { result[id] = pair.value }
            }
        }
        set {
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: newValue.map { (String($0.key), $0.value) }), forKey: "knownMonitors")
        }
    }
}
