import AppKit
import Combine
import SwiftUI

/// Owns one NSStatusItem per enabled stat and the shared popover.
@MainActor
final class MenuBarCoordinator: NSObject, NSPopoverDelegate {
    private let store: StatsStore
    private let settings = AppSettings.shared
    private let popover = NSPopover()
    private var items: [MenuBarStat: NSStatusItem] = [:]
    private var currentStats: [MenuBarStat] = []
    private var currentInterval: Double
    private var currentMemoryTemplate = ""
    private var settingsSubscription: AnyCancellable?
    private var processSamplingActive = false
    private var closeObserver: NSObjectProtocol?

    init(store: StatsStore) {
        self.store = store
        currentInterval = settings.refreshInterval
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let hosting = NSHostingController(rootView: PopoverView(
            store: store,
            openDashboard: { [weak self] in self?.openDashboard() },
            openSettingsWindow: { [weak self] in self?.openSettingsAction() }))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        rebuildItems()

        closeObserver = NotificationCenter.default.addObserver(
            forName: .macStatsClosePopover, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.popover.isShown else { return }
                    self.popover.performClose(nil)
                }
            }

        store.onUpdate = { [weak self] in self?.refreshTitles() }
        settingsSubscription = settings.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.settingsChanged() }
        }
    }

    // MARK: - Item lifecycle

    private func desiredStats() -> [MenuBarStat] {
        MenuBarStat.allCases.filter {
            settings.menuBarStats.contains($0.rawValue) && StatPresentation.isAvailable($0, store: store)
        }
    }

    private func settingsChanged() {
        // The memory item's width depends on its display options, so a change
        // there also forces a rebuild.
        let memoryTemplate = StatPresentation.templateTitle(for: .memory, settings: settings)
        if desiredStats() != currentStats || memoryTemplate != currentMemoryTemplate {
            currentMemoryTemplate = memoryTemplate
            rebuildItems()
        }
        if settings.refreshInterval != currentInterval {
            currentInterval = settings.refreshInterval
            store.restartTimer()
        }
        refreshTitles()
    }

    /// Status items are inserted right-to-left, so rebuilding everything in
    /// reverse keeps the configured display order stable.
    private func rebuildItems() {
        for (_, item) in items {
            NSStatusBar.system.removeStatusItem(item)
        }
        items = [:]
        currentStats = desiredStats()
        for stat in currentStats.reversed() {
            items[stat] = makeStatusItem(for: stat)
        }
        refreshTitles()
    }

    private func makeStatusItem(for stat: MenuBarStat) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            // Render the widest plausible content once and freeze the item at
            // that width, so it never shifts as values change.
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            if stat == .network {
                // The ↓/↑ prefixes in the lines make an icon redundant.
                button.attributedTitle = Self.twoLineTitle(top: "↓ 99.9 MB/s", bottom: "↑ 99.9 MB/s")
            } else {
                let sizingSymbols = stat == .battery ? ["battery.100percent.bolt"] : stat.symbolCandidates
                button.image = Self.symbolImage(candidates: sizingSymbols, description: stat.label)
                button.title = "\u{2009}" + StatPresentation.templateTitle(for: stat, settings: settings)
            }
            button.sizeToFit()
            item.length = ceil(button.frame.width)

            if stat != .network {
                button.image = Self.symbolImage(candidates: stat.symbolCandidates, description: stat.label)
            }
            button.title = " --"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "MacStats — \(stat.label)"
        }
        return item
    }

    private static func symbolImage(candidates: [String], description: String) -> NSImage? {
        for name in candidates {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: description) {
                image.isTemplate = true
                return image
            }
        }
        return nil
    }

    // MARK: - Titles

    private func refreshTitles() {
        for (stat, item) in items {
            guard let button = item.button else { continue }
            switch stat {
            case .network:
                let lines = StatPresentation.networkLines(store: store)
                button.attributedTitle = Self.twoLineTitle(top: lines.down, bottom: lines.up)
            case .battery:
                button.title = "\u{2009}" + StatPresentation.title(for: stat, store: store, settings: settings)
                button.image = Self.symbolImage(candidates: [StatPresentation.symbolName(for: stat, store: store)],
                                                description: "Battery level")
            default:
                button.title = "\u{2009}" + StatPresentation.title(for: stat, store: store, settings: settings)
            }
        }
    }

    /// Compact stacked two-line title for a status item (iStat style).
    private static func twoLineTitle(top: String, bottom: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 9
        paragraph.maximumLineHeight = 9
        paragraph.alignment = .right
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium),
            .paragraphStyle: paragraph,
            .baselineOffset: -4,
        ]
        return NSAttributedString(string: "\(top)\n\(bottom)", attributes: attributes)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu(from: sender)
        } else {
            togglePopover(sender)
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        if popover.isShown { popover.performClose(nil) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openDashboardAction), keyEquivalent: "d").target = self
        menu.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacStats", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openDashboardAction() { openDashboard() }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    @objc private func openSettingsAction() {
        if popover.isShown { popover.performClose(nil) }
        SettingsWindowController.shared.show()
    }

    func openDashboard() {
        if popover.isShown { popover.performClose(nil) }
        DashboardWindowController.shared.show()
    }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        if settings.showTopProcesses { store.beginProcessSampling() }
        processSamplingActive = settings.showTopProcesses
    }

    func popoverDidClose(_ notification: Notification) {
        if processSamplingActive { store.endProcessSampling() }
        processSamplingActive = false
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate()
        }
    }
}
