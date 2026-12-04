import AppKit
import SwiftUI

/// The full-size Dashboard window. While it's open MacStats behaves like a
/// regular app (Dock icon, ⌘-Tab); closing it returns to menu-bar-only.
@MainActor
final class DashboardWindowController: NSObject, NSWindowDelegate {
    static let shared = DashboardWindowController()

    private var window: NSWindow?
    private let store = StatsStore.shared

    func show(page: DashboardPage? = nil) {
        if let page { DashboardNavigation.shared.selection = page }
        if window == nil {
            let hosting = NSHostingController(rootView: DashboardView(store: store))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.title = "MacStats"
            window.setContentSize(NSSize(width: 1040, height: 720))
            window.minSize = NSSize(width: 760, height: 520)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MacStatsDashboard")
            if !window.setFrameUsingName("MacStatsDashboard") {
                window.center()
            }
            window.delegate = self
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if !isSampling {
            isSampling = true
            store.beginProcessSampling()
        }
    }

    private var isSampling = false

    func windowWillClose(_ notification: Notification) {
        if isSampling {
            isSampling = false
            store.endProcessSampling()
        }
        store.wantsAllProcesses = false
        // Drop the view tree so a closed dashboard doesn't keep re-rendering
        // on every sample; it's rebuilt on the next show().
        let closing = window
        window = nil
        DispatchQueue.main.async {
            closing?.contentViewController = nil
            AppWindows.returnToAccessoryIfIdle(excluding: closing)
        }
    }
}

/// Shared rule: MacStats is a regular app (Dock, ⌘-Tab) only while one of its
/// titled windows is open or minimised.
@MainActor
enum AppWindows {
    static func returnToAccessoryIfIdle(excluding closing: NSWindow?) {
        let hasWindows = NSApp.windows.contains {
            $0 !== closing && ($0.isVisible || $0.isMiniaturized)
                && $0.styleMask.contains(.titled) && $0.level == .normal
        }
        if !hasWindows { NSApp.setActivationPolicy(.accessory) }
    }
}
