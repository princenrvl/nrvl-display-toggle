// The URL scheme and command line: nrvl-display://<action>?monitor=<name>&value=<n>
import Foundation

enum Command: Equatable {
    enum PowerAction: String { case toggle, on, off, handoff }
    case power(PowerAction, monitor: String)
    /// value is a percentage; relative values ("+10", "-10") adjust the current level.
    case level(VCP, monitor: String?, value: Int, relative: Bool)
    case mute(monitor: String?)
    case scene(String)
    case allOn
}

func parseCommand(_ url: URL) -> Command? {
    guard url.scheme == "nrvl-display", let action = url.host?.lowercased() else { return nil }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func param(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
    let monitor = param("monitor")
    switch action {
    case "toggle", "on", "off", "handoff":
        guard let monitor else { return nil }
        return .power(Command.PowerAction(rawValue: action)!, monitor: monitor)
    case "brightness", "volume":
        guard let raw = param("value") else { return nil }
        let relative = raw.hasPrefix("+") || raw.hasPrefix("-")
        guard let value = Int(raw.hasPrefix("+") ? String(raw.dropFirst()) : raw), relative || (0...100).contains(value) else { return nil }
        return .level(action == "brightness" ? .brightness : .volume, monitor: monitor, value: value, relative: relative)
    case "mute":
        return .mute(monitor: monitor)
    case "scene":
        return param("name").map(Command.scene)
    case "all-on":
        return .allOn
    default:
        return nil
    }
}

/// Turns command-line arguments into the URL the running app handles, e.g. `toggle dell` or `brightness dell +10`.
func commandURL(_ args: [String]) -> URL? {
    guard let action = args.first?.lowercased() else { return nil }
    var components = URLComponents()
    components.scheme = "nrvl-display"
    components.host = action
    let rest = Array(args.dropFirst())
    switch action {
    case "brightness", "volume":
        // The value is last; a monitor name before it is optional.
        guard let value = rest.last else { return nil }
        components.queryItems = [URLQueryItem(name: "value", value: value)]
        if rest.count > 1 { components.queryItems!.append(URLQueryItem(name: "monitor", value: rest.dropLast().joined(separator: " "))) }
    case "scene":
        components.queryItems = [URLQueryItem(name: "name", value: rest.joined(separator: " "))]
    case "all-on":
        break
    default:
        if !rest.isEmpty { components.queryItems = [URLQueryItem(name: "monitor", value: rest.joined(separator: " "))] }
    }
    return components.url
}
