// Attaching and detaching monitors, and the list of monitors the app knows.
import AppKit

// Private CoreGraphics call macOS itself uses to detach a display; no public API does this.
@_silgen_name("CGSConfigureDisplayEnabled")
func CGSConfigureDisplayEnabled(_ config: CGDisplayConfigRef?, _ display: CGDirectDisplayID, _ enabled: Bool) -> CGError

struct Monitor: Equatable {
    let id: CGDirectDisplayID
    let name: String
    let isOn: Bool
    /// Settings and shortcuts are keyed by this.
    var key: String { String(id) }
}

/// Every monitor the app knows, sorted by name so each keeps the same place in the menu.
func orderedMonitors(active: [CGDirectDisplayID: String], known: [CGDirectDisplayID: String]) -> [Monitor] {
    known.merging(active) { _, current in current }
        .map { Monitor(id: $0.key, name: $0.value, isOn: active[$0.key] != nil) }
        .sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
}

/// The monitor a name from a URL or the command line means: an exact name first, then a unique part of one.
func findMonitor(_ query: String, in monitors: [Monitor]) -> Monitor? {
    let q = query.lowercased()
    if let exact = monitors.first(where: { $0.name.lowercased() == q || $0.key == q }) { return exact }
    let partial = monitors.filter { $0.name.lowercased().contains(q) }
    return partial.count == 1 ? partial[0] : nil
}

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

/// Nameless screens are temporary macOS placeholders, and AirPlay ones are TVs with no cable, KVM or DDC: neither is a monitor to hand off.
func isMonitor(named name: String) -> Bool { !name.isEmpty && !name.hasSuffix("(AirPlay)") }

/// Screens macOS is drawing on right now, built-in included.
func activeScreens() -> [CGDirectDisplayID: String] {
    var result: [CGDirectDisplayID: String] = [:]
    for screen in NSScreen.screens {
        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, isMonitor(named: screen.localizedName) {
            result[id] = screen.localizedName
        }
    }
    return result
}

/// The screen the mouse pointer is on.
func displayUnderPointer() -> CGDirectDisplayID? {
    let point = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    return screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
}
