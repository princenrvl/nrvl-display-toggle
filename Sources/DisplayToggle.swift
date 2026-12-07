// NRVL Display Toggle — NRVL Apps, created by NRVL in NRVL Labs.
// Menu bar app that detaches external monitors from the Mac without powering them off,
// so each monitor's built-in KVM can show another computer.
import AppKit
import Carbon.HIToolbox
import ServiceManagement

// Private CoreGraphics call macOS itself uses to detach a display; no public API does this.
@_silgen_name("CGSConfigureDisplayEnabled")
func CGSConfigureDisplayEnabled(_ config: CGDisplayConfigRef?, _ display: CGDirectDisplayID, _ enabled: Bool) -> CGError

struct Monitor: Equatable {
    let id: CGDirectDisplayID
    let name: String
    let isOn: Bool
}

/// Every monitor the app knows, sorted by name so each keeps the same shortcut number.
func orderedMonitors(active: [CGDirectDisplayID: String], known: [CGDirectDisplayID: String]) -> [Monitor] {
    known.merging(active) { _, current in current }
        .map { Monitor(id: $0.key, name: $0.value, isOn: active[$0.key] != nil) }
        .sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
}

// ⌃⌥⌘1 … ⌃⌥⌘9; the digit key codes are not consecutive.
let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

struct DisplayError: LocalizedError {
    let errorDescription: String?
}

func setEnabled(_ id: CGDirectDisplayID, _ on: Bool) throws {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success else {
        throw DisplayError(errorDescription: "macOS could not start a display change.")
    }
    let err = CGSConfigureDisplayEnabled(config, id, on)
    guard err == .success else {
        CGCancelDisplayConfiguration(config)
        throw DisplayError(errorDescription: "macOS refused the change (error \(err.rawValue)).")
    }
    // forSession: logging out or restarting always brings every monitor back.
    guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
        throw DisplayError(errorDescription: "macOS could not apply the change.")
    }
}

/// The brief on-screen badge, like the macOS volume one, so a shortcut press is never silent.
final class HUD {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    var hideWork: DispatchWorkItem?

    init() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let blur = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        blur.material = .hudWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 24
        panel.contentView = blur
        icon.symbolConfiguration = .init(pointSize: 72, weight: .regular)
        icon.contentTintColor = .labelColor
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        for label in [title, subtitle] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
        }
        let stack = NSStackView(views: [icon, title, subtitle])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(16, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: blur.widthAnchor, constant: -24),
        ])
    }

    func show(symbol: String, title text: String, subtitle detail: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        title.stringValue = text
        subtitle.stringValue = detail
        // The badge goes where macOS draws its own: low and centred on the screen with the menu bar.
        if let screen = NSScreen.screens.first {
            let frame = screen.frame
            panel.setFrameOrigin(NSPoint(x: frame.midX - 110, y: frame.minY + frame.height * 0.14))
        }
        hideWork?.cancel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(text) \(detail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let work = DispatchWorkItem { [panel] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 }) { panel.orderOut(nil) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var monitors: [Monitor] = []
    var hotKeys: [EventHotKeyRef] = []
    var hotKeyCount = 0
    var lastToggle = Date.distantPast
    let hud = HUD()

    // A detached monitor has no NSScreen, so its ID and name are remembered here.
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

    func activeScreens() -> [CGDirectDisplayID: String] {
        var result: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                result[id] = screen.localizedName
            }
        }
        return result
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.button?.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "NRVL Display Toggle")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        installHotKeyHandler()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }

    @objc func refresh() {
        // The built-in screen is left alone: with the lid closed it cannot be turned on anyway.
        let external = activeScreens().filter { CGDisplayIsBuiltin($0.key) == 0 }
        known = known.merging(external) { _, current in current }
        monitors = orderedMonitors(active: external, known: known)
        registerHotKeys(count: min(monitors.count, digitKeys.count))
        // One screen icon while a monitor is handed off, two when all are on.
        let symbol = monitors.allSatisfy(\.isOn) ? "display.2" : "display"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "NRVL Display Toggle")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        menu.addItem(.sectionHeader(title: "Monitors"))
        if monitors.isEmpty {
            let none = NSMenuItem(title: "No external monitors", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for (index, monitor) in monitors.enumerated() {
            let item = NSMenuItem(title: monitor.name, action: #selector(menuToggle(_:)), keyEquivalent: index < digitKeys.count ? String(index + 1) : "")
            item.keyEquivalentModifierMask = [.control, .option, .command]
            item.state = monitor.isOn ? .on : .off
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let allOn = NSMenuItem(title: "Turn All Monitors On", action: #selector(turnAllOn), keyEquivalent: "")
        allOn.target = self
        allOn.isEnabled = monitors.contains { !$0.isOn }
        menu.addItem(allOn)
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        let about = NSMenuItem(title: "About NRVL Display Toggle", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: "Quit NRVL Display Toggle", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func menuToggle(_ sender: NSMenuItem) {
        toggle(at: sender.tag)
    }

    func toggle(at index: Int) {
        // shortcut: the global hotkey and the open menu can both catch the same key press, so a second toggle within 1 s is dropped.
        guard Date().timeIntervalSince(lastToggle) > 1, monitors.indices.contains(index) else { return }
        lastToggle = Date()
        let monitor = monitors[index]
        if monitor.isOn {
            // Counts every screen, built-in included: with nothing left on you could not see to turn one back.
            if activeScreens().count <= 1 {
                showAlert("\(monitor.name) is the only screen on", "Turning it off would leave you with no screen. Turn another monitor on first.")
                return
            }
            perform(monitor, on: false)
        } else {
            perform(monitor, on: true)
        }
    }

    func perform(_ monitor: Monitor, on: Bool) {
        do {
            try setEnabled(monitor.id, on)
        } catch {
            showAlert("Couldn't turn \(on ? "on" : "off") \(monitor.name)", error.localizedDescription)
            return
        }
        hud.show(symbol: on ? "display" : "arrow.left.arrow.right",title: monitor.name, subtitle: on ? "Back on this Mac" : "Handed off")
        guard on else { return }
        // An unplugged monitor stays listed as off; if it never comes back, drop it so the list stays honest.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            guard activeScreens()[monitor.id] == nil else { return }
            known.removeValue(forKey: monitor.id)
            refresh()
            showAlert("\(monitor.name) didn't come back", "It may be unplugged or on another port. It was removed from the list and will reappear once macOS sees it again.")
        }
    }

    @objc func turnAllOn() {
        for monitor in monitors where !monitor.isOn { perform(monitor, on: true) }
    }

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

    @objc func showAbout() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let credits = NSAttributedString(
            string: "An NRVL Apps product\nCreated by NRVL in NRVL Labs\n\nShortcuts: ⌃⌥⌘ + the monitor's number in the menu.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: center])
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

    // MARK: Global shortcuts (Carbon hotkeys need no Accessibility permission)

    func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData!).takeUnretainedValue()
            DispatchQueue.main.async {
                delegate.refresh()
                delegate.toggle(at: Int(hotKey.id))
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func registerHotKeys(count: Int) {
        guard count != hotKeyCount else { return }
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        hotKeyCount = count
        for index in 0..<count {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4E52_564C), id: UInt32(index)) // "NRVL"
            // A combination another app already owns fails here; the menu item still works.
            if RegisterEventHotKey(UInt32(digitKeys[index]), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                hotKeys.append(ref)
            }
        }
    }
}

if CommandLine.arguments.contains("--self-test") {
    let list = orderedMonitors(active: [2: "DELL U2723QE"], known: [2: "old name", 1: "BenQ PD2730S", 3: "acer"])
    precondition(list.map(\.name) == ["acer", "BenQ PD2730S", "DELL U2723QE"], "sorted by name, current name wins")
    precondition(list.map(\.isOn) == [false, false, true], "only active monitors are on")
    precondition(Set(digitKeys).count == 9, "nine distinct shortcut keys")
    print("self-test passed")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
