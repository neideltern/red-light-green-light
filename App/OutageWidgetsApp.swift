import AppKit
import SwiftUI
import UserNotifications

@main
struct OutageWidgetsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // AppDelegate controls the settings window (agent app without a Dock icon and a menu bar).
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()
    lazy var airAlerts = AirAlertsModel(store: model.store, places: model.places)
    private var window: NSWindow?

    /// Start at login: macOS marks the launch event as `keyAELaunchedAsLogInItem`.
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAsLoginItem = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        model.onPlacesChange = { [weak self] places in self?.airAlerts.update(places: places) }
        model.start()
        airAlerts.start()
        log.info("Launched as login item: \(self.launchedAsLoginItem)")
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
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(model).environmentObject(airAlerts))
            let w = NSWindow(contentViewController: hosting)
            w.title = "Red Light, Green Light"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 600, height: 820))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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
