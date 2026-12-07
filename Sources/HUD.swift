// The brief on-screen badge, like the macOS volume one, so a shortcut press is never silent.
import AppKit

final class HUD {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 220), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    let level = NSLevelIndicator()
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
        level.levelIndicatorStyle = .continuousCapacity
        level.minValue = 0
        level.maxValue = 100
        level.fillColor = .labelColor
        level.translatesAutoresizingMaskIntoConstraints = false
        level.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let stack = NSStackView(views: [icon, title, subtitle, level])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(16, after: icon)
        stack.setCustomSpacing(12, after: subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: blur.widthAnchor, constant: -24),
        ])
    }

    /// Shows the badge on `display` (or the menu bar screen); `percent` adds a level bar.
    func show(symbol: String, title text: String, subtitle detail: String, percent: Int? = nil, on display: CGDirectDisplayID? = nil) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        title.stringValue = text
        subtitle.stringValue = detail
        level.isHidden = percent == nil
        level.doubleValue = Double(percent ?? 0)
        let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display }
            ?? NSScreen.screens.first
        // The badge goes where macOS draws its own: low and centred.
        if let frame = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - 110, y: frame.minY + frame.height * 0.14))
        }
        hideWork?.cancel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        let spoken = percent.map { "\(text) \(detail) \($0) percent" } ?? "\(text) \(detail)"
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let work = DispatchWorkItem { [panel] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 }) { panel.orderOut(nil) }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }
}
