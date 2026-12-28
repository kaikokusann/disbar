import AppKit
import os

/// Disbar's life outside its window: launching (invisibly at login), reopening and quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "com.stuible.Disbar", category: "launch")
    let window = WindowModel()
    /// True once this process holds the instance lock and has started.
    private var hasStarted = false
    private static let showWindowRequest = Notification.Name("com.stuible.Disbar.showWindow")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let backgroundFlag = CommandLine.arguments.contains("--background")
        let loginItem = LoginItemManager.wasLaunchedAtLogin
        let background = backgroundFlag || loginItem
        let forceReapply = CommandLine.arguments.contains("--reapply")

        if AppMover.moveToApplicationsIfNeeded() { return }
        log.notice("Launch: login item=\(loginItem), --background=\(backgroundFlag)")
        if claimInstance() {
            start(background: background, forceReapply: forceReapply)
        } else if background {
            exit(0)
        } else {
            waitForInstance(forceReapply: forceReapply)
        }
    }

    /// Another process holds the lock: either the copy this one replaces, still quitting, or a running
    /// Disbar that this launch was forced beside. Nothing starts here unless the lock is released.
    private func waitForInstance(forceReapply: Bool) {
        requestRunningInstanceWindow()
        Task {
            let deadline = ContinuousClock.now + .seconds(10)
            while !claimInstance() {
                if ContinuousClock.now >= deadline {
                    log.notice("Another instance is still running; exiting")
                    exit(0)
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            start(background: false, forceReapply: forceReapply)
        }
    }

    private func requestRunningInstanceWindow() {
        if let id = Bundle.main.bundleIdentifier {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Self.showWindowRequest, object: Bundle.main.bundleIdentifier, userInfo: nil,
            deliverImmediately: true)
    }

    private func start(background: Bool, forceReapply: Bool) {
        hasStarted = true
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showWindowRequest, object: Bundle.main.bundleIdentifier, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.window.open() }
        }
        installTerminationSignalHandler()
        LoginItemManager.migrateLegacyLaunchAgent()
        _ = UpdaterManager.shared
        FileAccess.restoreBookmarks()

        MenuBarHidingManager.shared.migrateIndicatorSettings()
        MenuBarHidingManager.shared.startIfActive(forceReapply: forceReapply)

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification,
                                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AccessRelauncher.disarm() }
        }

        if !background { window.open() }
    }

    // Only the holder of this lock starts workers or shows the window. The running-app list alone can
    // miss a simultaneous launch that hasn't finished registering with macOS yet.
    private func claimInstance() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return true }
        let url = URL.applicationSupportDirectory.appendingPathComponent("\(id).lock")
        let flags = O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW
        let descriptor = open(url.path, flags, S_IRUSR | S_IWUSR)
        // Keep the descriptor open until process exit. Child processes must not inherit it.
        if descriptor >= 0 { return true }
        let error = errno
        if error == EWOULDBLOCK { return false }
        log.error("Could not lock the app instance (errno \(error))")
        return true
    }

    private var terminationSource: DispatchSourceSignal?

    /// `kill`/launchd send SIGTERM, which skips applicationWillTerminate and would orphan the
    /// `log stream` child. Stop watchers first, then exit.
    private func installTerminationSignalHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MenuBarHidingManager.shared.handleApplicationWillTerminate()
            exit(0)
        }
        source.resume()
        terminationSource = source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        log.notice("Reopen requested: visible windows=\(flag)")
        if hasStarted {
            window.open()
        } else {
            requestRunningInstanceWindow()
        }
        return false
    }

    /// `WindowModel.didClose()` decides, since Disbar usually keeps running without its window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AccessRelauncher.handleTermination()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarHidingManager.shared.handleApplicationWillTerminate()
    }
}
