import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    var openDashboard: () -> Void = {}
    var openSettingsWindow: () -> Void = { SettingsWindowController.shared.show() }

    @State private var contentHeight: CGFloat = 400

    private var sections: [PopoverSection] {
        settings.popoverOrder
            .compactMap(PopoverSection.init(rawValue:))
            .filter { settings.popoverEnabled.contains($0.rawValue) && SectionAvailability.isAvailable($0, store: store) }
    }

    private var maxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 900
        return max(320, min(screen - 120, 820))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical) {
                VStack(spacing: 8) {
                    if sections.isEmpty {
                        EmptyHint(text: "No sections enabled — choose some in Settings.")
                            .padding(.vertical, 30)
                    }
                    ForEach(sections) { section in
                        SectionView(section: section, store: store)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                })
            }
            .scrollIndicators(.automatic)
            .frame(height: min(contentHeight, maxHeight - 64))
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
        }
        .frame(width: 360)
        .environment(\.cardLayout, .compact)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(SystemInfo.computerName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("Up \(DurationFormat.compact(store.uptime.uptime)) · Awake \(DurationFormat.compact(store.uptime.awake))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("Time since boot, and time the Mac has been awake since its last sleep")
            }
            Spacer()
            HeaderButton(symbol: "macwindow", help: "Open Dashboard (⌘D)") { openDashboard() }
                .keyboardShortcut("d", modifiers: .command)
            HeaderButton(symbol: "gearshape", help: "Settings (⌘,)") {
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            Menu {
                Button("Open Dashboard") { openDashboard() }
                Button("Open Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Divider()
                Button("Expand All Sections") {
                    withAnimation(.snappy) { settings.collapsedSections = [] }
                }
                Button("Collapse All Sections") {
                    withAnimation(.snappy) { settings.collapsedSections = Set(PopoverSection.allCases.map(\.rawValue)) }
                }
                Divider()
                Button("Settings…") {
                    NSApp.activate()
                    openSettings()
                }
                Button("Quit MacStats") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }
}

extension PopoverView {
    fileprivate func openSettings() {
        openSettingsWindow()
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Circular hover-highlighted toolbar button.
struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(hovered ? 0.1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Maps a section to its view; shared by the popover and the dashboard.
struct SectionView: View {
    let section: PopoverSection
    @ObservedObject var store: StatsStore

    var body: some View {
        switch section {
        case .cpu: CPUSectionView(store: store)
        case .memory: MemorySectionView(store: store)
        case .fans: FansSectionView(store: store)
        case .temperatures: TemperaturesSectionView(store: store)
        case .network: NetworkSectionView(store: store)
        case .disk: DiskSectionView(store: store)
        case .gpu: GPUSectionView(store: store)
        case .battery: BatterySectionView(store: store)
        case .bluetooth: BluetoothSectionView(store: store)
        }
    }
}

/// Hardware-dependent sections are hidden on Macs that lack the hardware
/// (fans on a MacBook Air, battery on a desktop…), so no empty cards show.
@MainActor
enum SectionAvailability {
    static func isAvailable(_ section: PopoverSection, store: StatsStore) -> Bool {
        switch section {
        case .fans: return store.sensorsSampler.fanCount > 0
        case .temperatures: return store.sensorsSampler.hasTemperatures
        case .battery: return store.batterySampler.hasBattery
        case .gpu: return store.latestGPU != nil || !store.gpuHistory.isEmpty
        case .bluetooth: return !store.bluetoothDevices.isEmpty
        default: return true
        }
    }
}
