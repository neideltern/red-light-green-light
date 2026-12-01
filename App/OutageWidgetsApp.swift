import AppKit
import OutageKit
import SwiftUI
import UserNotifications

@main
struct OutageWidgetsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // AppDelegate controls the app window. The app is an agent (LSUIElement): it has no Dock icon
        // while the window is closed.
        Settings { EmptyView() }
            .commands {
                // The standard "Settings…" item opens the app window, not the empty Settings scene.
                CommandGroup(replacing: .appSettings) {
                    Button(tr("Налаштування…", "Settings…")) { appDelegate.showSettings() }
                        .keyboardShortcut(",")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()
    lazy var airAlerts = AirAlertsModel(store: model.store, places: model.places)
    private var window: NSWindow?

    /// Start at login: macOS marks the launch event as `keyAELaunchedAsLogInItem`.
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginEvent = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        launchedAsLoginItem = loginEvent || Self.launchedWithSession
        log.notice("Launch: login event \(loginEvent), with session \(Self.launchedWithSession)")
    }

    /// The app started together with the user session.
    /// The login event is not always available: macOS can start the app again with
    /// "Reopen windows when logging back in", or start it with SMAppService without the event.
    /// Thus, the app also compares its start time with the start of the Dock and Finder (they start at login).
    private static let launchedWithSession: Bool = {
        let sessionApps = ["com.apple.dock", "com.apple.finder"]
        // `launchDate` is nil for the Dock and Finder. Thus, read the process start time from the kernel.
        let starts = NSWorkspace.shared.runningApplications
            .filter { sessionApps.contains($0.bundleIdentifier ?? "") }
            .compactMap { processStart($0.processIdentifier) }
        log.notice("Session start: \(starts.min()?.description ?? "unknown", privacy: .public)")
        guard let sessionStart = starts.min() else {
            // No start time: use the system uptime.
            return ProcessInfo.processInfo.systemUptime < sessionWindow
        }
        return Date.now.timeIntervalSince(sessionStart) < sessionWindow
    }()

    /// The app starts in the background if it starts less than this time after the session start.
    /// If you start the app manually in this time, click the app icon again to open the window.
    private static let sessionWindow: TimeInterval = 3 * 60

    /// The start time of a process (`kinfo_proc.kp_proc.p_starttime`).
    private static func processStart(_ pid: pid_t) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let t = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        model.onPlacesChange = { [weak self] places in self?.airAlerts.update(places: places) }
        model.start()
        airAlerts.start()
        log.notice("Launched as login item: \(self.launchedAsLoginItem)")
        // At login, run in the background without a window. When the user starts the app, show the window.
        if !launchedAsLoginItem {
            showSettings()
        }
    }

    /// The user starts the app again from Finder / Spotlight / Launchpad.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    /// A click on the widget: outagewidgets://settings
    func application(_ application: NSApplication, open urls: [URL]) {
        showSettings()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func showSettings() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainWindowRoot().environmentObject(model).environmentObject(airAlerts))
            // SwiftUI puts the toolbar and the title of NavigationSplitView into the window.
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentViewController: hosting)
            w.title = "Red Light, Green Light"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 880, height: 640))
            w.isReleasedWhenClosed = false
            // Do not restore the window at login: the window opens only on a user action.
            w.isRestorable = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("MainWindow")
            window = w
        }
        // Show the Dock icon while the window is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The window closes: the app goes back to the background without a Dock icon.
    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run { showSettings() }
    }
}
