import AppKit
import Security

/// Disbar must live in /Applications (macOS ties permissions and the login item to that path).
/// If launched from anywhere else (Downloads, a DMG, an App Translocation mount), offer to move it.
@MainActor
enum AppMover {
    private static let destination = URL(fileURLWithPath: "/Applications/Disbar.app")

    /// Returns true if the app is relaunching from /Applications and this instance should exit.
    static func moveToApplicationsIfNeeded() -> Bool {
        let current = Bundle.main.bundleURL.standardizedFileURL
        let path = current.path
        if path.hasPrefix("/Applications/") { return false }
        // Local developer builds (./build/Disbar.app) are left alone.
        if path.contains("/build/") && !path.contains("/AppTranslocation/") { return false }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = String(localized: "Move Disbar to your Applications folder?")
        alert.informativeText = String(localized: "macOS only lets Disbar keep its permissions and start at login when it runs from Applications. Disbar will move itself and reopen.")
        alert.addButton(withTitle: String(localized: "Move to Applications"))
        alert.addButton(withTitle: String(localized: "Quit"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return true
        }

        do {
            try install(current, at: destination)
        } catch {
            let fail = NSAlert()
            fail.messageText = String(localized: "Couldn't move Disbar")
            fail.informativeText = String(localized: "Please drag Disbar into your Applications folder in Finder, then open it from there.\n\n\(error.localizedDescription)")
            fail.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([current])
            NSApp.terminate(nil)
            return true
        }

        // Quit any other running copy. The new one waits for it to exit before starting.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        where app != NSRunningApplication.current {
            app.terminate()
        }

        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
            Task { @MainActor in
                if let error {
                    NSAlert(error: error).runModal()
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                } else if !path.contains("/AppTranslocation/") && !path.hasPrefix("/Volumes/") {
                    // Remove the original download (translocated copies are read-only mounts; skip those).
                    try? FileManager.default.trashItem(at: current, resultingItemURL: nil)
                }
                NSApp.terminate(nil)
            }
        }
        return true
    }

    /// Puts a copy of `source` at `destination`, moving any app already there to the Trash.
    /// The installed app is left in place unless a complete copy is ready to take over.
    private static func install(_ source: URL, at destination: URL) throws {
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent)
        try files.copyItem(at: source, to: staged)
        // The copy keeps the download's quarantine flag, so Gatekeeper would ask about it a
        // second time. This copy is the one the user just approved, so clear the flag.
        clearQuarantine(at: staged)
        try verifySignature(of: staged)

        var previous: NSURL?
        if files.fileExists(atPath: destination.path) {
            try files.trashItem(at: destination, resultingItemURL: &previous)
        }
        do {
            try files.moveItem(at: staged, to: destination)
        } catch {
            if let previous { try? files.moveItem(at: previous as URL, to: destination) }
            throw error
        }
    }

    /// Fails if anything sealed by the app's signature is missing or altered, nested code included.
    private static func verifySignature(of app: URL) throws {
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        if status == errSecSuccess, let code {
            let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
            status = SecStaticCodeCheckValidity(code, flags, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private static func clearQuarantine(at url: URL) {
        let name = "com.apple.quarantine"
        removexattr(url.path, name, XATTR_NOFOLLOW)
        guard let files = FileManager.default.enumerator(atPath: url.path) else { return }
        for case let file as String in files {
            removexattr(url.appendingPathComponent(file).path, name, XATTR_NOFOLLOW)
        }
    }
}
