import AppKit
import ServiceManagement
import SwiftUI
import WidgetKit

/// Native Settings window: toolbar tabs (like every Apple app) via
/// NSTabViewController, each pane a SwiftUI Form that sizes the window.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(pane: SettingsPane? = nil) {
        if window == nil {
            let tabs = SettingsTabViewController()
            tabs.tabStyle = .toolbar
            tabs.transitionOptions = [.allowUserInteraction]
            for pane in SettingsPane.allCases {
                let hosting = NSHostingController(rootView: pane.view.frame(width: 520))
                hosting.sizingOptions = [.preferredContentSize]
                let item = NSTabViewItem(viewController: hosting)
                item.label = pane.title
                item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
                item.identifier = pane.rawValue
                tabs.addTabViewItem(item)
            }
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        if let pane, let tabs = window?.contentViewController as? NSTabViewController,
           let index = SettingsPane.allCases.firstIndex(of: pane) {
            tabs.selectedTabViewItemIndex = index
        }
        if NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.regular)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        let closing = window
        DispatchQueue.main.async {
            AppWindows.returnToAccessoryIfIdle(excluding: closing)
        }
    }
}

private final class SettingsTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let label = tabViewItem?.label { view.window?.title = label }
        resizeWindow(to: tabViewItem?.viewController)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        resizeWindow(to: tabViewItems[selectedTabViewItemIndex].viewController)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        if viewController === tabViewItems[selectedTabViewItemIndex].viewController {
            resizeWindow(to: viewController)
        }
    }

    private func resizeWindow(to controller: NSViewController?) {
        guard let window = view.window, let controller else { return }
        let size = controller.preferredContentSize == .zero
            ? controller.view.fittingSize : controller.preferredContentSize
        guard size.height > 0 else { return }
        let content = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        var frame = window.frame
        frame.origin.y += frame.height - content.height
        frame.size = content.size
        window.setFrame(frame, display: true, animate: window.isVisible)
    }
}

enum SettingsPane: String, CaseIterable {
    case general, menuBar, popover, widgets, about

    var title: String {
        switch self {
        case .general: return "General"
        case .menuBar: return "Menu Bar"
        case .popover: return "Popover"
        case .widgets: return "Widgets"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .popover: return "rectangle.stack"
        case .widgets: return "square.grid.2x2"
        case .about: return "info.circle"
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .general: GeneralSettingsPane()
        case .menuBar: MenuBarSettingsPane()
        case .popover: PopoverSettingsPane()
        case .widgets: WidgetsSettingsPane()
        case .about: AboutPane()
        }
    }
}

/// Kept so `Settings { SettingsView() }` and previews still work.
struct SettingsView: View {
    var body: some View {
        GeneralSettingsPane().frame(width: 520)
    }
}

// MARK: - General

private struct GeneralSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $launchAtLogin) {
                    Text("Launch at login")
                    Text("Start MacStats automatically when you log in.")
                }
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Sampling") {
                Picker(selection: $settings.refreshInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                } label: {
                    Text("Refresh every")
                    Text("Shorter intervals feel livelier but use a little more energy.")
                }
                Picker("Graph history", selection: $settings.graphHistoryMinutes) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                }
                Picker("Battery graph", selection: $settings.batteryGraphHours) {
                    Text("1 hour").tag(1)
                    Text("12 hours").tag(12)
                    Text("24 hours").tag(24)
                }
            }

            Section {
                Button("Open Dashboard") { DashboardWindowController.shared.show() }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Menu Bar

private struct MenuBarSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var store = StatsStore.shared

    var body: some View {
        Form {
            Section {
                ForEach(MenuBarStat.allCases) { stat in
                    let available = StatPresentation.isAvailable(stat, store: store)
                    Toggle(isOn: menuBarBinding(stat)) {
                        HStack(spacing: 10) {
                            Text(stat.label)
                            Spacer()
                            MenuBarItemPreview(stat: stat, store: store)
                        }
                    }
                    .disabled(!available)
                }
            } header: {
                Text("Items")
            } footer: {
                Text("Each item gets a fixed width so the menu bar never jumps. Click any item to open the popover; right-click for more.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Memory item") {
                Toggle("Show percentage", isOn: $settings.memoryShowPercent)
                Toggle("Show gigabytes", isOn: $settings.memoryShowGB)
                Picker("Gigabytes show", selection: $settings.memoryGBMode) {
                    Text("Used").tag(MemoryGBMode.used)
                    Text("Available").tag(MemoryGBMode.available)
                }
                .pickerStyle(.segmented)
                .disabled(!settings.memoryShowGB)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func menuBarBinding(_ stat: MenuBarStat) -> Binding<Bool> {
        Binding(
            get: { settings.menuBarStats.contains(stat.rawValue) },
            set: { enabled in
                if enabled { settings.menuBarStats.insert(stat.rawValue) } else { settings.menuBarStats.remove(stat.rawValue) }
            }
        )
    }
}

// MARK: - Popover

private struct PopoverSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var store = StatsStore.shared

    var body: some View {
        Form {
            Section {
                List {
                    ForEach(settings.popoverOrder, id: \.self) { raw in
                        if let section = PopoverSection(rawValue: raw) {
                            row(section)
                        }
                    }
                    .onMove { from, to in
                        settings.popoverOrder.move(fromOffsets: from, toOffset: to)
                    }
                }
                .frame(height: CGFloat(settings.popoverOrder.count) * 34 + 8)
                .scrollDisabled(true)
            } header: {
                Text("Sections")
            } footer: {
                Text("Drag to reorder. Sections for hardware this Mac doesn’t have are hidden automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: $settings.showTopProcesses) {
                    Text("Show top processes")
                    Text("List the busiest apps in the CPU and Memory cards.")
                }
                Button("Expand all collapsed cards") { settings.collapsedSections = [] }
                    .disabled(settings.collapsedSections.isEmpty)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ section: PopoverSection) -> some View {
        let available = SectionAvailability.isAvailable(section, store: store)
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            IconBadge(symbol: section.metric.symbol, tint: section.metric.tint, size: 20)
            Text(section.label)
            if !available {
                Text("Not available on this Mac")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Toggle("", isOn: popoverBinding(section))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!available)
        }
        .frame(height: 26)
    }

    private func popoverBinding(_ section: PopoverSection) -> Binding<Bool> {
        Binding(
            get: { settings.popoverEnabled.contains(section.rawValue) },
            set: { enabled in
                if enabled { settings.popoverEnabled.insert(section.rawValue) } else { settings.popoverEnabled.remove(section.rawValue) }
            }
        )
    }
}

// MARK: - Widgets

private struct WidgetsSettingsPane: View {
    @ObservedObject private var store = StatsStore.shared

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.blue.gradient)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Desktop widgets").font(.headline)
                        Text("Right-click the desktop and choose **Edit Widgets…**, then search for **MacStats**. Drag a widget onto the desktop or into Notification Center.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                let entry = StatsEntry(date: store.lastUpdate, snapshot: store.makeWidgetSnapshot(now: store.lastUpdate))
                HStack(alignment: .top, spacing: 14) {
                    WidgetPreviewTile(width: 150, height: 150) {
                        OverviewWidgetView(entry: entry, familyOverride: .systemSmall)
                    }
                    WidgetPreviewTile(width: 150, height: 150) {
                        StatWidgetView(entry: entry, familyOverride: .systemSmall)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("**Overview** — small, medium and large: CPU, memory, GPU, disk, network and battery.")
                        Text("**Stat** — small and medium: one stat with gauge and history. Right-click it on the desktop → *Edit “Stat”* to pick which.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            } header: {
                Text("Live preview")
            }
            Section {
                LabeledContent("Last update for widgets") {
                    Text(store.lastUpdate, style: .relative) + Text(" ago")
                }
                Button("Refresh widgets now") {
                    SharedStorage.write(store.makeWidgetSnapshot())
                    WidgetCenter.shared.reloadAllTimelines()
                }
            } footer: {
                Text("macOS decides how often widgets redraw (typically every few minutes). MacStats must be running for widgets to show fresh data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Rounded tile approximating the system widget chrome, for previews.
struct WidgetPreviewTile<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(12)
            .frame(width: width, height: height)
            .background(LinearGradient(colors: [Color(nsColor: .windowBackgroundColor),
                                                Color(nsColor: .underPageBackgroundColor)],
                                       startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
            .allowsHitTesting(false)
    }
}

// MARK: - About

private struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("MacStats")
                .font(.system(size: 22, weight: .bold))
            Text(version)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("A free, native system monitor for your Mac.")
                .font(.callout)
            VStack(spacing: 2) {
                Text("\(SystemInfo.computerName)")
                Text("\(SystemInfo.chipName) · \(ByteFormat.gigabytes(SystemInfo.physicalMemory)) · \(SystemInfo.osVersion)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            Link("github.com/fschifone/MacStats", destination: URL(string: "https://github.com/fschifone/MacStats")!)
                .font(.caption)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

// MARK: - Live previews

/// Live rendering of a menu bar item, as it looks in the menu bar right now.
struct MenuBarItemPreview: View {
    let stat: MenuBarStat
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Group {
            if StatPresentation.isAvailable(stat, store: store) {
                HStack(spacing: 4) {
                    if stat == .network {
                        let lines = StatPresentation.networkLines(store: store)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(lines.down)
                            Text(lines.up)
                        }
                        .font(.system(size: 7.5, weight: .medium))
                        .monospacedDigit()
                    } else {
                        Image(systemName: StatPresentation.symbolName(for: stat, store: store))
                            .font(.system(size: 11))
                        Text(StatPresentation.title(for: stat, store: store, settings: settings))
                            .font(.system(size: 11))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.primary)
            } else {
                Text("Not available")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
