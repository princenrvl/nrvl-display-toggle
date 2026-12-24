// The menu bar item, its menu, and every action the menu, shortcuts and URLs can run.
import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let store = Store.shared
    let hud = HUD()
    let windows = WindowKeeper()
    lazy var hotkeys = Hotkeys { [weak self] action in self?.perform(action) }
    var lastPowerChange = Date.distantPast
    var updater: Updater!
    /// Last DDC readings: "display-control" → (current, max). Absent means unknown, not unsupported.
    var levels: [String: (current: Int, max: Int)] = [:]
    /// Displays that didn't answer DDC, so the menu skips their sliders.
    var noDDC: Set<CGDirectDisplayID> = []
    var settingsWindow: NSWindow?
    var subscriptions: Set<AnyCancellable> = []

    var monitors: [Monitor] { store.monitors }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Earlier versions saved placeholder and AirPlay screens as monitors; drop them and the shortcuts they took.
        var settings = store.settings
        for (id, name) in store.known where !isMonitor(named: name) { settings.forget(monitor: String(id)) }
        store.settings = settings
        store.known = store.known.filter { isMonitor(named: $0.value) }
        store.$settings.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.registerShortcuts() } }.store(in: &subscriptions)
        refresh()
        updater = Updater(hud: hud, showAlert: { [weak self] in self?.showAlert($0, $1) })
    }

    @objc func screensChanged() {
        DDC.shared.reset()
        noDDC = []
        refresh()
    }

    func refresh() {
        // The built-in screen is left alone: with the lid closed it cannot be turned on anyway.
        let external = activeScreens().filter { CGDisplayIsBuiltin($0.key) == 0 }
        let known = store.known
        let updated = known.merging(external) { _, current in current }
        if updated != known { store.known = updated }
        store.monitors = orderedMonitors(active: external, known: updated)
        // Assigned back only when something changed, so a refresh doesn't fire every settings observer.
        var seeded = store.settings
        seedDefaultShortcuts(&seeded, monitors: monitors)
        if seeded != store.settings { store.settings = seeded }
        registerShortcuts()
        // One screen icon while a monitor is handed off, two when all are on.
        let symbol = monitors.allSatisfy(\.isOn) ? "display.2" : "display"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "NRVL Display Toggle")
    }

    func registerShortcuts() {
        // Shortcuts for removed scenes are dropped; monitor shortcuts stay so they work when it is plugged in again.
        let scenes = Set(store.settings.scenes.map { "scene:\($0.id)" })
        hotkeys.register(store.settings.shortcuts.filter { !$0.key.hasPrefix("scene:") || scenes.contains($0.key) })
    }

    func monitor(withKey key: String) -> Monitor? { monitors.first { $0.key == key } }

    // MARK: Actions

    func perform(_ action: String) {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "toggle": if let m = monitor(withKey: parts[1]) { toggle(m) }
        case "handoff": if let m = monitor(withKey: parts[1]) { handOff(m) }
        case "brightness.up": adjust(.brightness, by: +1)
        case "brightness.down": adjust(.brightness, by: -1)
        case "volume.up": adjust(.volume, by: +1)
        case "volume.down": adjust(.volume, by: -1)
        case "mute": toggleMute(displayUnderPointer())
        case "allon": turnAllOn()
        case "scene": if let scene = store.settings.scenes.first(where: { $0.id.uuidString == parts[1] }) { apply(scene) }
        default: break
        }
    }

    /// shortcut: a global hotkey and the open menu can both catch one key press, so a second power change within 1 s is dropped.
    func debounced() -> Bool {
        guard Date().timeIntervalSince(lastPowerChange) > 1 else { return false }
        lastPowerChange = Date()
        return true
    }

    func toggle(_ monitor: Monitor) {
        guard debounced() else { return }
        monitor.isOn ? turnOff(monitor) : turnOn(monitor)
    }

    /// Counts every screen, built-in included: with nothing left on you could not see to turn one back.
    func canTurnOff(_ monitor: Monitor, alsoLeaving others: Int = 0) -> Bool {
        if activeScreens().count - others <= 1 {
            showAlert("\(monitor.name) is the only screen on", "Turning it off would leave you with no screen. Turn another monitor on first.")
            return false
        }
        return true
    }

    func turnOff(_ monitor: Monitor, checked: Bool = false, rememberWindows: Bool = true, detail: String = "Handed off") {
        guard monitor.isOn, checked || canTurnOff(monitor) else { return }
        if rememberWindows && store.settings.restoreWindows { windows.remember(monitor.id) }
        do {
            try setEnabled(monitor.id, false)
        } catch {
            showAlert("Couldn't turn off \(monitor.name)", error.localizedDescription)
            return
        }
        hud.show(symbol: "arrow.left.arrow.right", title: monitor.name, subtitle: detail)
    }

    func turnOn(_ monitor: Monitor, then: (() -> Void)? = nil) {
        guard !monitor.isOn else { then?(); return }
        do {
            try setEnabled(monitor.id, true)
        } catch {
            showAlert("Couldn't turn on \(monitor.name)", error.localizedDescription)
            return
        }
        hud.show(symbol: "display", title: monitor.name, subtitle: "Back on this Mac")
        let wasHandedOff = store.handedOff.remove(monitor.id) != nil
        whenActive(monitor.id) { [self] cameBack in
            guard cameBack else {
                // An unplugged monitor stays listed as off; if it never comes back, drop it so the list stays honest.
                store.known.removeValue(forKey: monitor.id)
                refresh()
                showAlert("\(monitor.name) didn't come back", "It may be unplugged or on another port. It was removed from the list and will reappear once macOS sees it again.")
                return
            }
            // Best effort: many monitors ignore input changes from an input they aren't showing.
            if wasHandedOff, let input = store.settings.macInput[monitor.key] { DDC.shared.write(monitor.id, .input, input) }
            if store.settings.restoreWindows { windows.restore(monitor.id) }
            then?()
        }
    }

    /// Calls back once macOS draws on `display` again (true), or after 8 s (false).
    func whenActive(_ display: CGDirectDisplayID, tries: Int = 16, _ done: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            if activeScreens()[display] != nil {
                // Give macOS a moment to finish arranging screens before windows move.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { done(true) }
            } else if tries > 0 {
                whenActive(display, tries: tries - 1, done)
            } else {
                done(false)
            }
        }
    }

    /// Switches the monitor to the other computer's input, then detaches it from this Mac.
    func handOff(_ monitor: Monitor, checked: Bool = false) {
        guard checked || debounced() else { return }
        guard monitor.isOn else { return }
        guard let input = store.settings.otherInput[monitor.key] else {
            showAlert("Choose the other computer's input", "Hand Off needs to know which input of \(monitor.name) your other computer is plugged into. Pick it in Settings › Monitors.")
            openSettings()
            return
        }
        guard checked || canTurnOff(monitor) else { return }
        DDC.shared.read(monitor.id, .input) { [self] current in
            guard let current else {
                showAlert("\(monitor.name) isn't answering", "It didn't respond to display control (DDC/CI), so its input can't be switched. Check that DDC/CI is on in the monitor's own menu, then try again. Plain on/off still works.")
                return
            }
            // While the monitor shows this Mac, its current input is the Mac's. Only the low byte is the input:
            // a Dell U2723QE repeats it in the high byte.
            let macInput = current.current & 0xFF
            if macInput != input { store.settings.macInput[monitor.key] = macInput }
            // Remember windows now: once the input switches, macOS may treat the monitor as unplugged and move them.
            if store.settings.restoreWindows { windows.remember(monitor.id) }
            DDC.shared.write(monitor.id, .input, input) { [self] ok in
                guard ok else {
                    showAlert("Couldn't switch \(monitor.name)", "The monitor didn't accept the input change.")
                    return
                }
                store.handedOff.insert(monitor.id)
                let detail = "Switched to \(inputName(input))"
                if activeScreens()[monitor.id] == nil {
                    hud.show(symbol: "arrow.left.arrow.right", title: monitor.name, subtitle: detail) // already gone: nothing left to detach
                } else {
                    turnOff(monitor, checked: true, rememberWindows: false, detail: detail)
                }
            }
        }
    }

    func turnAllOn() {
        for monitor in monitors where !monitor.isOn { turnOn(monitor) }
    }

    /// Steps a level on the monitor under the pointer, the way the Mac's own brightness keys do: 16 steps.
    func adjust(_ control: VCP, by direction: Int) {
        guard let display = ddcDisplayUnderPointer() else { return }
        withLevel(display, control) { [self] level in
            let step = max(1, level.max / 16)
            setLevel(display, control, to: min(level.max, max(0, level.current + direction * step)), max: level.max)
        }
    }

    /// Reads a level (cached when possible) and hands it over; says so on screen when the monitor can't.
    func withLevel(_ display: CGDirectDisplayID, _ control: VCP, _ use: @escaping ((current: Int, max: Int)) -> Void) {
        if let cached = levels["\(display)-\(control.rawValue)"] { return use(cached) }
        DDC.shared.read(display, control) { [self] level in
            guard let level, level.max > 0 else {
                noDDC.insert(display)
                hud.show(symbol: "exclamationmark.triangle", title: activeScreens()[display] ?? "Monitor",
                         subtitle: "Doesn't answer display control", on: display)
                return
            }
            levels["\(display)-\(control.rawValue)"] = level
            use(level)
        }
    }

    func setLevel(_ display: CGDirectDisplayID, _ control: VCP, to value: Int, max: Int, showHUD: Bool = true) {
        levels["\(display)-\(control.rawValue)"] = (value, max)
        DDC.shared.write(display, control, value)
        guard showHUD else { return }
        let percent = value * 100 / max
        let symbol = control == .brightness ? "sun.max.fill" : (percent == 0 ? "speaker.fill" : "speaker.wave.2.fill")
        hud.show(symbol: symbol, title: activeScreens()[display] ?? "Monitor", subtitle: control == .brightness ? "Brightness" : "Volume", percent: percent, on: display)
    }

    func toggleMute(_ display: CGDirectDisplayID?) {
        guard let display = display.flatMap({ CGDisplayIsBuiltin($0) == 0 ? $0 : nil }) ?? ddcDisplayUnderPointer() else { return }
        DDC.shared.read(display, .mute) { [self] state in
            guard let state else {
                hud.show(symbol: "speaker.slash", title: activeScreens()[display] ?? "Monitor", subtitle: "Mute isn't supported", on: display)
                return
            }
            let muted = state.current != 1
            DDC.shared.write(display, .mute, muted ? 1 : 2)
            hud.show(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", title: activeScreens()[display] ?? "Monitor",
                     subtitle: muted ? "Muted" : "Sound on", on: display)
        }
    }

    /// The external monitor under the pointer; the badge explains when the pointer is on the built-in screen.
    func ddcDisplayUnderPointer() -> CGDirectDisplayID? {
        guard let display = displayUnderPointer(), CGDisplayIsBuiltin(display) == 0 else {
            hud.show(symbol: "cursorarrow.rays", title: "Point at a monitor", subtitle: "Brightness and volume follow the pointer")
            return nil
        }
        return display
    }

    func apply(_ scene: Scene) {
        guard debounced() else { return }
        let states = monitors.compactMap { m in scene.monitors[m.key].map { (m, $0) } }
        // Monitors come on first, and others go off only once they're back, so the Mac is never left without a screen.
        let arriving = DispatchGroup()
        for (monitor, state) in states where state.power == .on && !monitor.isOn {
            arriving.enter()
            turnOn(monitor) { [self] in
                if let b = state.brightness { setPercent(monitor.id, .brightness, b) }
                arriving.leave()
            } // a monitor that never comes back never leaves the group, so nothing is turned off
        }
        for (monitor, state) in states where monitor.isOn && state.power != .off && state.power != .handOff {
            if let b = state.brightness { setPercent(monitor.id, .brightness, b) }
        }
        arriving.notify(queue: .main) { [self] in
            refresh()
            let leaving = monitors.compactMap { m in scene.monitors[m.key].flatMap { m.isOn && ($0.power == .off || $0.power == .handOff) ? (m, $0) : nil } }
            if activeScreens().count - leaving.count < 1 {
                showAlert("\(scene.name) would turn off every screen", "Its monitors were left on. Edit the scene so at least one screen stays on.")
                return
            }
            for (monitor, state) in leaving {
                state.power == .handOff ? handOff(monitor, checked: true) : turnOff(monitor, checked: true)
            }
        }
        hud.show(symbol: "rectangle.3.group", title: scene.name, subtitle: "Scene applied")
    }

    func setPercent(_ display: CGDirectDisplayID, _ control: VCP, _ percent: Int, showHUD: Bool = false) {
        withLevel(display, control) { [self] level in
            setLevel(display, control, to: percent * level.max / 100, max: level.max, showHUD: showHUD)
        }
    }

    // MARK: URL scheme (and the command line, which opens these URLs)

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { run(url) }
    }

    func run(_ url: URL) {
        refresh()
        guard let command = parseCommand(url) else {
            return hud.show(symbol: "questionmark.circle", title: "Unknown command", subtitle: url.absoluteString)
        }
        func named(_ name: String?) -> Monitor?? {
            guard let name else { return .some(nil) }
            guard let m = findMonitor(name, in: monitors) else {
                hud.show(symbol: "questionmark.circle", title: "No monitor called", subtitle: name)
                return nil
            }
            return .some(m)
        }
        switch command {
        case let .power(action, name):
            guard let found = named(name), let monitor = found else { return }
            switch action {
            case .toggle: toggle(monitor)
            case .on: turnOn(monitor)
            case .off: turnOff(monitor)
            case .handoff: handOff(monitor)
            }
        case let .level(control, name, value, relative):
            guard let found = named(name) else { return }
            guard let display = found?.id ?? ddcDisplayUnderPointer() else { return }
            withLevel(display, control) { [self] level in
                let target = relative ? level.current + value * level.max / 100 : value * level.max / 100
                setLevel(display, control, to: min(level.max, max(0, target)), max: level.max)
            }
        case let .mute(name):
            guard let found = named(name) else { return }
            toggleMute(found?.id)
        case let .scene(name):
            guard let scene = store.settings.scenes.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                return hud.show(symbol: "questionmark.circle", title: "No scene called", subtitle: name)
            }
            apply(scene)
        case .allOn:
            turnAllOn()
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        build(menu)
        // Fresh readings for the sliders; the menu is rebuilt in place if anything changed.
        for monitor in monitors where monitor.isOn && !noDDC.contains(monitor.id) {
            for control in [VCP.brightness, .volume] {
                DDC.shared.read(monitor.id, control) { [self] level in
                    let key = "\(monitor.id)-\(control.rawValue)"
                    if let level, level.max > 0 { levels[key] = level } else if control == .brightness { noDDC.insert(monitor.id) }
                    updateSliders(in: menu)
                }
            }
        }
    }

    func build(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcuts = store.settings.shortcuts
        func item(_ title: String, _ action: Selector?, shortcut: Shortcut? = nil, represented: Any? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: shortcut?.key ?? "")
            item.keyEquivalentModifierMask = shortcut?.cocoaModifiers ?? []
            item.target = self
            item.representedObject = represented
            return item
        }

        menu.addItem(.sectionHeader(title: "Monitors"))
        if monitors.isEmpty {
            let none = item("No external monitors", nil)
            none.isEnabled = false
            menu.addItem(none)
        }
        for monitor in monitors {
            let toggle = item(monitor.name, #selector(menuToggle(_:)), shortcut: shortcuts["toggle:\(monitor.key)"], represented: monitor.key)
            toggle.state = monitor.isOn ? .on : .off
            menu.addItem(toggle)
            guard monitor.isOn, !noDDC.contains(monitor.id) else { continue }
            for control in [VCP.brightness, .volume] where levels["\(monitor.id)-\(control.rawValue)"] != nil {
                menu.addItem(sliderItem(monitor, control))
            }
        }

        menu.addItem(.separator())
        let handOffMenu = NSMenu()
        for monitor in monitors {
            let input = store.settings.otherInput[monitor.key].map(inputName) ?? "choose input…"
            let entry = item("\(monitor.name) → \(input)", #selector(menuHandOff(_:)), shortcut: shortcuts["handoff:\(monitor.key)"], represented: monitor.key)
            entry.isEnabled = monitor.isOn
            handOffMenu.addItem(entry)
        }
        if monitors.isEmpty { handOffMenu.addItem(item("No external monitors", nil)) }
        let handOff = item("Hand Off to Other Computer", nil)
        handOff.submenu = handOffMenu
        menu.addItem(handOff)

        let scenesMenu = NSMenu()
        for scene in store.settings.scenes {
            scenesMenu.addItem(item(scene.name, #selector(menuScene(_:)), shortcut: shortcuts["scene:\(scene.id)"], represented: scene.id.uuidString))
        }
        if !store.settings.scenes.isEmpty { scenesMenu.addItem(.separator()) }
        scenesMenu.addItem(item("Edit Scenes…", #selector(openSettings)))
        let scenes = item("Scenes", nil)
        scenes.submenu = scenesMenu
        menu.addItem(scenes)

        let allOn = item("Turn All Monitors On", #selector(menuAllOn), shortcut: shortcuts["allon"])
        allOn.isEnabled = monitors.contains { !$0.isOn }
        menu.addItem(allOn)

        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), shortcut: Shortcut(keyCode: 0, carbonModifiers: UInt32(cmdKey), key: ",")))
        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item(updater.available.map { "Update to \($0.version)…" } ?? "Check for Updates…", #selector(menuUpdate)))
        menu.addItem(item("About NRVL Display Toggle", #selector(showAbout)))
        menu.addItem(NSMenuItem(title: "Quit NRVL Display Toggle", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func sliderItem(_ monitor: Monitor, _ control: VCP) -> NSMenuItem {
        let isBrightness = control == .brightness
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        let icon = NSImageView(frame: NSRect(x: 22, y: 4, width: 18, height: 18))
        icon.image = NSImage(systemSymbolName: isBrightness ? "sun.max" : "speaker.wave.2", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        let slider = NSSlider(frame: NSRect(x: 46, y: 3, width: 196, height: 20))
        let level = levels["\(monitor.id)-\(control.rawValue)"]!
        slider.minValue = 0
        slider.maxValue = Double(level.max)
        slider.doubleValue = Double(level.current)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.identifier = NSUserInterfaceItemIdentifier("\(monitor.id)-\(control.rawValue)")
        slider.setAccessibilityLabel("\(monitor.name) \(isBrightness ? "brightness" : "volume")")
        view.addSubview(icon)
        view.addSubview(slider)
        let item = NSMenuItem()
        item.view = view
        return item
    }

    func updateSliders(in menu: NSMenu) {
        var shown = Set<String>()
        for item in menu.items {
            guard let slider = item.view?.subviews.compactMap({ $0 as? NSSlider }).first, let id = slider.identifier?.rawValue else { continue }
            shown.insert(id)
            if let level = levels[id] { slider.doubleValue = Double(level.current) }
        }
        let wanted = monitors.filter { $0.isOn && !noDDC.contains($0.id) }
            .flatMap { m in [VCP.brightness, .volume].filter { levels["\(m.id)-\($0.rawValue)"] != nil }.map { "\(m.id)-\($0.rawValue)" } }
        if Set(wanted) != shown { build(menu) } // a monitor answered (or stopped answering) for the first time
    }

    @objc func sliderMoved(_ slider: NSSlider) {
        guard let parts = slider.identifier?.rawValue.split(separator: "-"), let display = CGDirectDisplayID(parts[0]),
              let control = UInt8(parts[1]).flatMap(VCP.init) else { return }
        setLevel(display, control, to: Int(slider.doubleValue.rounded()), max: Int(slider.maxValue), showHUD: false)
    }

    @objc func menuToggle(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let m = monitor(withKey: key) { toggle(m) }
    }

    @objc func menuHandOff(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let m = monitor(withKey: key) { handOff(m) }
    }

    @objc func menuScene(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { perform("scene:\(id)") }
    }

    @objc func menuAllOn() { turnAllOn() }

    @objc func menuUpdate() { updater.available == nil ? updater.check(asked: true) : updater.offer() }

    @objc func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("Couldn't change Launch at Login", error.localizedDescription)
        }
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(
                hotkeys: hotkeys, onClose: { [weak self] in self?.registerShortcuts() })))
            window.title = "NRVL Display Toggle Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Frees the Settings views, whose once-a-second permission check would otherwise run until quit.
    func windowWillClose(_ notification: Notification) {
        settingsWindow?.contentViewController = nil
        settingsWindow = nil
    }

    @objc func showAbout() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let credits = NSMutableAttributedString(
            string: "An NRVL Apps product\nCreated by NRVL in NRVL Labs\n",
            attributes: [.foregroundColor: NSColor.secondaryLabelColor])
        credits.append(NSAttributedString(string: "github.com/princenrvl", attributes: [.link: URL(string: "https://github.com/princenrvl")!]))
        credits.addAttributes([.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: center], range: NSRange(location: 0, length: credits.length))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    func showAlert(_ title: String, _ message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
