import SwiftUI

@main
struct MacStatsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
        }
        .commands {
            // Route ⌘, to the native toolbar-tab Settings window.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindowController.shared.show() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button("Dashboard") { DashboardWindowController.shared.show() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: MenuBarCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tighten the gaps between this app's status items to system-item
        // density (read by AppKit when the items are created).
        UserDefaults.standard.register(defaults: [
            "NSStatusItemSpacing": 6,
            "NSStatusItemSelectionPadding": 8,
        ])
        let store = StatsStore.shared
        coordinator = MenuBarCoordinator(store: store)
        store.start()
        DebugSnapshots.runIfRequested()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Handle macstats:// URLs directly; the SwiftUI lifecycle doesn't
        // reliably forward them to application(_:open:) for menu bar apps.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURLEvent(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    /// macstats://dashboard[/<section>] — used by the desktop widgets.
    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string), url.scheme == "macstats" else { return }
        Task { @MainActor in
            let name = url.pathComponents.dropFirst().first ?? ""
            if name == "processes" {
                DashboardWindowController.shared.show(page: .processes)
                return
            }
            let section: PopoverSection? = switch name {
            case "temperature": .temperatures
            case "fan": .fans
            default: PopoverSection(rawValue: name)
            }
            DashboardWindowController.shared.show(page: section.map { .section($0) } ?? .overview)
        }
    }
}
