// The Settings window: monitors' inputs, shortcuts, scenes, and window restore.
import AppKit
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    let hotkeys: Hotkeys
    let onClose: () -> Void
    @ObservedObject var store = Store.shared

    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            MonitorsTab().tabItem { Label("Monitors", systemImage: "display.2") }
            ShortcutsTab(hotkeys: hotkeys, reregister: onClose).tabItem { Label("Shortcuts", systemImage: "command") }
            ScenesTab().tabItem { Label("Scenes", systemImage: "rectangle.3.group") }
        }
        .padding(20)
        .frame(width: 600, height: 500)
    }
}

// MARK: General

struct GeneralTab: View {
    @ObservedObject var store = Store.shared
    @State var trusted = WindowKeeper.isTrusted
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Windows") {
                Toggle("Move windows back when a monitor returns", isOn: Binding(
                    get: { store.settings.restoreWindows },
                    set: { on in
                        store.settings.restoreWindows = on
                        if on && !trusted { WindowKeeper.requestTrust() }
                    }))
                if store.settings.restoreWindows && !trusted {
                    HStack {
                        Label("Needs Accessibility permission to move other apps' windows.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Section("Automation") {
                Text("Shortcuts, Raycast, Alfred and scripts can run any action with a link:")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(["nrvl-display://toggle?monitor=dell", "nrvl-display://handoff?monitor=benq",
                             "nrvl-display://brightness?monitor=dell&value=60", "nrvl-display://volume?value=+10",
                             "nrvl-display://scene?name=PC%20mode", "nrvl-display://all-on"], id: \.self) { Text($0) }
                }
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                Text("In the Shortcuts app, use the **Open URLs** action. The README lists every command.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = WindowKeeper.isTrusted }
    }
}

// MARK: Monitors

struct MonitorsTab: View {
    @ObservedObject var store = Store.shared

    var body: some View {
        Form {
            if store.monitors.isEmpty { Text("No external monitors.").foregroundStyle(.secondary) }
            ForEach(store.monitors, id: \.id) { monitor in
                Section(monitor.name) {
                    let binding = Binding<Int?>(
                        get: { store.settings.otherInput[monitor.key] },
                        set: { store.settings.otherInput[monitor.key] = $0 })
                    Picker("Other computer is on", selection: binding) {
                        Text("Not set").tag(Int?.none)
                        ForEach(knownInputs, id: \.code) { Text($0.name).tag(Int?.some($0.code)) }
                        if let code = binding.wrappedValue, !knownInputs.contains(where: { $0.code == code }) {
                            Text("Input \(code)").tag(Int?.some(code))
                        }
                    }
                    TextField("Input code (if your monitor uses its own)", value: binding, format: .number)
                    if let mac = store.settings.macInput[monitor.key] {
                        LabeledContent("This Mac is on", value: inputName(mac))
                    }
                }
            }
            Text("Hand Off switches the monitor to the other computer's input, then hands it off. It needs DDC/CI, which some monitors turn off in their own menu.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

// MARK: Shortcuts

struct ShortcutsTab: View {
    let hotkeys: Hotkeys
    let reregister: () -> Void
    @ObservedObject var store = Store.shared

    var rows: [(action: String, title: String)] {
        store.monitors.flatMap { [("toggle:\($0.key)", "Toggle \($0.name)"), ("handoff:\($0.key)", "Hand off \($0.name)")] }
            + [("brightness.up", "Brightness up"), ("brightness.down", "Brightness down"),
               ("volume.up", "Volume up"), ("volume.down", "Volume down"), ("mute", "Mute"), ("allon", "Turn all monitors on")]
            + store.settings.scenes.map { ("scene:\($0.id)", "Scene: \($0.name)") }
    }

    var body: some View {
        Form {
            Section {
                ForEach(rows, id: \.action) { row in
                    LabeledContent(row.title) {
                        ShortcutRecorder(action: row.action, hotkeys: hotkeys, reregister: reregister)
                    }
                }
            } footer: {
                Text("Click a shortcut, then press the new keys. Delete clears it, Esc cancels. Brightness and volume follow the monitor under the pointer.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ShortcutRecorder: View {
    let action: String
    let hotkeys: Hotkeys
    let reregister: () -> Void
    @ObservedObject var store = Store.shared
    @State var recording = false
    @State var monitor: Any?

    var body: some View {
        Button(recording ? "Press keys…" : (store.settings.shortcuts[action]?.display ?? "Record")) {
            recording ? stop() : start()
        }
        .frame(minWidth: 120)
        .foregroundStyle(store.settings.shortcuts[action] == nil && !recording ? .secondary : .primary)
        .accessibilityLabel(store.settings.shortcuts[action].map { "Shortcut \($0.display), click to change" } ?? "No shortcut, click to record")
        .onDisappear { if recording { stop() } }
    }

    func start() {
        recording = true
        hotkeys.pause() // otherwise an existing shortcut fires instead of being recorded
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape:
                stop()
            case kVK_Delete, kVK_ForwardDelete:
                store.settings.shortcuts[action] = nil
                stop()
            default:
                let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
                // A shortcut without ⌃, ⌥ or ⌘ would swallow ordinary typing everywhere.
                guard !flags.intersection([.control, .option, .command]).isEmpty,
                      let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { NSSound.beep(); return nil }
                var carbon = 0
                if flags.contains(.control) { carbon |= controlKey }
                if flags.contains(.option) { carbon |= optionKey }
                if flags.contains(.shift) { carbon |= shiftKey }
                if flags.contains(.command) { carbon |= cmdKey }
                let shortcut = Shortcut(keyCode: UInt32(event.keyCode), carbonModifiers: UInt32(carbon), key: key)
                // One shortcut, one action: taking it moves it here.
                for (other, existing) in store.settings.shortcuts where existing == shortcut { store.settings.shortcuts[other] = nil }
                store.settings.shortcuts[action] = shortcut
                stop()
            }
            return nil
        }
    }

    func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotkeys.resume()
        reregister()
    }
}

// MARK: Scenes

struct ScenesTab: View {
    @ObservedObject var store = Store.shared

    var body: some View {
        Form {
            ForEach($store.settings.scenes) { $scene in
                Section {
                    TextField("Name", text: $scene.name)
                    ForEach(store.monitors, id: \.id) { monitor in
                        SceneMonitorRow(monitor: monitor, state: Binding(
                            get: { scene.monitors[monitor.key] ?? SceneState() },
                            set: { scene.monitors[monitor.key] = $0 }))
                    }
                    Button("Delete Scene", role: .destructive) {
                        store.settings.scenes.removeAll { $0.id == scene.id }
                    }
                }
            }
            Section {
                Button("Add Scene") {
                    store.settings.scenes.append(Scene(name: "Scene \(store.settings.scenes.count + 1)"))
                }
            } footer: {
                Text("A scene sets several monitors at once, for example \"PC mode\": hand off the Dell and dim the BenQ. Give it a shortcut in the Shortcuts tab.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct SceneMonitorRow: View {
    let monitor: Monitor
    @Binding var state: SceneState

    var body: some View {
        VStack(alignment: .leading) {
            Picker(monitor.name, selection: $state.power) {
                ForEach(Power.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            HStack {
                Text("Set brightness").foregroundStyle(.secondary)
                Spacer()
                if let brightness = state.brightness {
                    Slider(value: Binding(get: { Double(brightness) }, set: { state.brightness = Int($0) }), in: 0...100)
                        .frame(width: 180)
                        .accessibilityLabel("\(monitor.name) brightness")
                    Text("\(brightness)%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                Toggle("Set \(monitor.name) brightness", isOn: Binding(
                    get: { state.brightness != nil },
                    set: { state.brightness = $0 ? 50 : nil }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .disabled(state.power == .off || state.power == .handOff)
        }
    }
}
