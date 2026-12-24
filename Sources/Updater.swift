// Finds newer releases on GitHub, says what changed, and replaces this app with the new one.
import AppKit
import CryptoKit
import UserNotifications

struct Update: Equatable {
    let version: String
    let notes: String
    let page: URL
    let download: URL
    let sha256: String
}

/// The update a GitHub "latest release" reply offers, or nil when it isn't newer or has no Mac download.
func availableUpdate(in reply: Data, current: String) -> Update? {
    struct Release: Decodable {
        struct Asset: Decodable { let name: String, digest: String?, browser_download_url: URL }
        let tag_name: String, body: String?, html_url: URL, assets: [Asset]
    }
    guard let release = try? JSONDecoder().decode(Release.self, from: reply) else { return nil }
    let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
    guard version.compare(current, options: .numeric) == .orderedDescending,
          let asset = release.assets.first(where: { $0.name.hasSuffix(".dmg") }),
          let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
    // Release notes list the changes first; the manual install steps after them don't matter here.
    let notes = (release.body ?? "").components(separatedBy: "**Install").first!.trimmingCharacters(in: .whitespacesAndNewlines)
    return Update(version: version, notes: notes, page: release.html_url, download: asset.browser_download_url,
                  sha256: String(digest.dropFirst("sha256:".count)))
}

final class Updater: NSObject, UNUserNotificationCenterDelegate {
    static let feed = URL(string: "https://api.github.com/repos/princenrvl/nrvl-display-toggle/releases/latest")!
    let hud: HUD
    let showAlert: (String, String) -> Void
    private(set) var available: Update?
    private var installing = false
    private var timer: Timer?
    private var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    init(hud: HUD, showAlert: @escaping (String, String) -> Void) {
        self.hud = hud
        self.showAlert = showAlert
        super.init()
        UNUserNotificationCenter.current().delegate = self
        // Asked at first launch, so permission is settled before there is anything to announce.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    /// `asked`: the user chose Check for Updates, so every outcome is shown.
    func check(asked: Bool = false) {
        var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async { [self] in
                guard let data, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    if asked { showAlert("Couldn't check for updates", error?.localizedDescription ?? "GitHub didn't answer as expected. Try again later.") }
                    return
                }
                available = availableUpdate(in: data, current: current)
                if asked {
                    available == nil ? showAlert("You're up to date", "NRVL Display Toggle \(current) is the latest version.") : offer()
                } else if let available {
                    notify(available)
                }
            }
        }.resume()
    }

    /// One notification per version; the menu keeps offering the update after that.
    private func notify(_ update: Update) {
        guard UserDefaults.standard.string(forKey: "notifiedVersion") != update.version else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { allowed, _ in
            // Recorded only now: while the permission question is unanswered, nothing has been announced.
            UserDefaults.standard.set(update.version, forKey: "notifiedVersion")
            // Without permission to notify, the update window is the only way to say it.
            guard allowed else { return DispatchQueue.main.async { self.offer() } }
            let content = UNMutableNotificationContent()
            content.title = "NRVL Display Toggle \(update.version) is available"
            content.body = String(plain(update.notes).characters)
            center.add(UNNotificationRequest(identifier: "update", content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        // After a relaunch the click can arrive before the first check has finished.
        DispatchQueue.main.async { self.available == nil ? self.check(asked: true) : self.offer() }
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    /// Shows what changed; Update Now does the rest.
    func offer() {
        guard let update = available, !installing else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "NRVL Display Toggle \(update.version) is available"
        alert.informativeText = "You have \(current). The app updates itself and reopens."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.textStorage?.setAttributedString(NSAttributedString(plain(update.notes)))
        text.font = .systemFont(ofSize: 12)
        text.textColor = .labelColor
        text.setAccessibilityLabel("What's new in \(update.version)")
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        installing = true
        hud.show(symbol: "arrow.down.circle", title: "Updating", subtitle: "Version \(update.version)")
        Task.detached { [self] in
            do {
                try await install(update)
                await MainActor.run { relaunch() }
            } catch {
                await MainActor.run {
                    installing = false
                    showAlert("Couldn't update", "\(error.localizedDescription)\n\nThe release page will open so you can download it yourself.")
                    NSWorkspace.shared.open(update.page)
                }
            }
        }
    }

    private func install(_ update: Update) async throws {
        let app = Bundle.main.bundleURL
        // macOS runs a quarantined app from a hidden read-only copy, and a disk image can't be written either.
        guard !app.path.contains("/AppTranslocation/"), !app.path.hasPrefix("/Volumes/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw DisplayError(errorDescription: "The app can't replace itself here. Move it to Applications first.")
        }
        // On the app's own disk, so the swap at the end is a rename and never leaves half an app.
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let (data, response) = try await URLSession.shared.data(from: update.download)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DisplayError(errorDescription: "The download failed.") }
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == update.sha256.lowercased() else {
            throw DisplayError(errorDescription: "The download is damaged: its checksum doesn't match the release.")
        }
        let image = work.appendingPathComponent("update.dmg"), mount = work.appendingPathComponent("mount")
        try data.write(to: image)
        try run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, image.path)
        defer { try? run("/usr/bin/hdiutil", "detach", "-quiet", "-force", mount.path) }

        let staged = work.appendingPathComponent("new.app")
        try run("/usr/bin/ditto", mount.appendingPathComponent("NRVL Display Toggle.app").path, staged.path)
        try run("/usr/bin/codesign", "--verify", "--strict", staged.path)
        let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == update.version else {
            throw DisplayError(errorDescription: "The download isn't version \(update.version) of this app.")
        }
        _ = try FileManager.default.replaceItemAt(app, withItemAt: staged, options: .usingNewMetadataOnly)
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DisplayError(errorDescription: "\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(process.terminationStatus)).")
        }
    }

    /// Opens the new version once this one has exited; opening earlier would only focus the old one.
    private func relaunch() {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec open \"$1\"",
                            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? helper.run()
        NSApp.terminate(nil)
    }
}

/// Release notes without their Markdown marks, keeping the line breaks.
func plain(_ markdown: String) -> AttributedString {
    let bullets = markdown.replacingOccurrences(of: "(?m)^[-*] ", with: "• ", options: .regularExpression)
        .replacingOccurrences(of: "(?m)^#+ ", with: "", options: .regularExpression)
    return (try? AttributedString(markdown: bullets, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(bullets)
}
