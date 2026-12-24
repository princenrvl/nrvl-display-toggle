// NRVL Display Toggle — NRVL Apps, created by NRVL in NRVL Labs.
// Menu bar app that hands external monitors to another computer (through the monitor's KVM) and back,
// and controls their brightness, volume and input from the keyboard.
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--self-test" {
    let list = orderedMonitors(active: [2: "DELL U2723QE"], known: [2: "old name", 1: "BenQ PD2730S", 3: "acer"])
    precondition(list.map(\.name) == ["acer", "BenQ PD2730S", "DELL U2723QE"], "sorted by name, current name wins")
    precondition(list.map(\.isOn) == [false, false, true], "only active monitors are on")
    precondition(isMonitor(named: "DELL U2723QE") && !isMonitor(named: "") && !isMonitor(named: "Living Room (AirPlay)"), "placeholders and AirPlay ignored")
    precondition(findMonitor("dell", in: list)?.id == 2 && findMonitor("e", in: list) == nil, "unique partial names only")

    precondition(ddcReadRequest(0x10) == [0x82, 0x01, 0x10, 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10], "read packet checksum")
    precondition(ddcWriteRequest(0x60, 0x11) == [0x84, 0x03, 0x60, 0x00, 0x11, 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x60 ^ 0x11], "write packet")
    // A real reply from a BenQ PD2730S (brightness 29 of 100), and the empty "busy" reply a Dell sent.
    precondition(ddcParseReply([0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x1D, 0x00, 0x00], vcp: 0x10)! == (29, 100), "parse reply")
    precondition(ddcParseReply([0x6E, 0x80, 0xBE, 0x00, 0xD6, 0x01, 0x00, 0xFF, 0x00, 0x01, 0x9D, 0x03], vcp: 0x10) == nil, "busy reply")

    precondition(parseCommand(URL(string: "nrvl-display://toggle?monitor=dell")!) == .power(.toggle, monitor: "dell"), "toggle URL")
    precondition(parseCommand(URL(string: "nrvl-display://volume?value=+10")!) == .level(.volume, monitor: nil, value: 10, relative: true), "relative URL")
    precondition(parseCommand(URL(string: "nrvl-display://brightness?monitor=benq&value=150")!) == nil, "out-of-range value")
    precondition(parseCommand(URL(string: "nrvl-display://toggle")!) == nil, "toggle needs a monitor")
    precondition(commandURL(["brightness", "DELL", "U2723QE", "-10"]).flatMap(parseCommand) == .level(.brightness, monitor: "DELL U2723QE", value: -10, relative: true), "CLI round trip")
    precondition(commandURL(["scene", "PC", "mode"]).flatMap(parseCommand) == .scene("PC mode"), "CLI scene")

    var settings = Settings()
    let monitors = [Monitor(id: 1, name: "A", isOn: true), Monitor(id: 2, name: "B", isOn: true)]
    seedDefaultShortcuts(&settings, monitors: monitors)
    precondition(settings.shortcuts["toggle:1"]?.display == "⌃⌥⌘1" && settings.shortcuts["handoff:2"]?.display == "⌃⌥⇧⌘2", "monitor defaults")
    precondition(settings.shortcuts["brightness.up"]?.display == "⌃⌥⌘↑", "global defaults")
    settings.shortcuts["toggle:1"] = nil
    seedDefaultShortcuts(&settings, monitors: monitors + [Monitor(id: 3, name: "C", isOn: true)])
    precondition(settings.shortcuts["toggle:1"] == nil, "a cleared shortcut stays cleared")
    precondition(settings.shortcuts["toggle:3"]?.display == "⌃⌥⌘1", "a new monitor takes the first free digit")
    settings.forget(monitor: "3")
    precondition(!settings.shortcuts.keys.contains { $0.hasSuffix(":3") } && settings.shortcuts["toggle:2"] != nil, "forgetting one monitor keeps the others")

    let reply = Data("""
    {"tag_name":"v1.10.0","html_url":"https://github.com/p","body":"- **New** things\\n\\n**Install:** steps","assets":[
    {"name":"a.exe","digest":"sha256:00","browser_download_url":"https://github.com/a.exe"},
    {"name":"a.dmg","digest":"sha256:ab","browser_download_url":"https://github.com/a.dmg"}]}
    """.utf8)
    let update = availableUpdate(in: reply, current: "1.9.0")
    precondition(update?.version == "1.10.0" && update?.sha256 == "ab" && update?.download.lastPathComponent == "a.dmg", "1.10 is newer than 1.9, Mac download picked")
    precondition(update.map { String(plain($0.notes).characters) } == "• New things", "notes stop before the install steps")
    precondition(availableUpdate(in: reply, current: "1.10.0") == nil && availableUpdate(in: reply, current: "2.0") == nil, "never the same or an older version")
    let windowsOnly = Data(String(decoding: reply, as: UTF8.self).replacingOccurrences(of: "a.dmg", with: "b.exe").utf8)
    precondition(availableUpdate(in: windowsOnly, current: "1.0") == nil, "a release without a Mac download isn't offered")
    print("self-test passed")
    exit(0)
}

// Command-line mode: `DisplayToggle toggle dell` opens the matching URL in the running app and exits.
if let action = arguments.first, !action.hasPrefix("-") {
    guard let url = commandURL(arguments) else {
        FileHandle.standardError.write("usage: DisplayToggle toggle|on|off|handoff <monitor> | brightness|volume [monitor] <0-100|+n|-n> | mute [monitor] | scene <name> | all-on\n".data(using: .utf8)!)
        exit(2)
    }
    let done = DispatchSemaphore(value: 0)
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    var failure: Error?
    NSWorkspace.shared.open(url, configuration: configuration) { _, error in
        failure = error
        done.signal()
    }
    done.wait()
    if let failure {
        FileHandle.standardError.write("Couldn't reach NRVL Display Toggle: \(failure.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
