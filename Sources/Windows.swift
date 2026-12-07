// Puts windows back on a monitor when it returns. Moving other apps' windows needs Accessibility permission.
import AppKit

final class WindowKeeper {
    /// Display → the windows that were on it, with their frames relative to the display's top-left corner.
    private var saved: [CGDirectDisplayID: [(window: AXUIElement, frame: CGRect)]] = [:]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the macOS prompt that sends the user to Privacy & Security › Accessibility.
    static func requestTrust() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    /// Remembers every standard window on `display`; call just before detaching it.
    func remember(_ display: CGDirectDisplayID) {
        guard Self.isTrusted else { return }
        let bounds = CGDisplayBounds(display) // global coordinates, top-left origin, like AX
        var windows: [(AXUIElement, CGRect)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
                  let list = value as? [AXUIElement] else { continue }
            for window in list {
                guard let frame = Self.frame(of: window), bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else { continue }
                windows.append((window, frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)))
            }
        }
        saved[display] = windows
    }

    /// Moves the remembered windows back once `display` is drawing again.
    func restore(_ display: CGDirectDisplayID) {
        guard let windows = saved.removeValue(forKey: display), !windows.isEmpty else { return }
        let origin = CGDisplayBounds(display).origin // the monitor may come back at a different place
        for (window, frame) in windows {
            var position = CGPoint(x: frame.minX + origin.x, y: frame.minY + origin.y)
            var size = frame.size
            if let p = AXValueCreate(.cgPoint, &position) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
            if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s) }
        }
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        // The attributes are AXValues by contract; a window that returns something else is skipped.
        guard CFGetTypeID(positionValue!) == AXValueGetTypeID(), CFGetTypeID(sizeValue!) == AXValueGetTypeID(),
              AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}
