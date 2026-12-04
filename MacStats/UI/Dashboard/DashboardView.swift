import SwiftUI

enum DashboardPage: Hashable {
    case overview
    case processes
    case section(PopoverSection)
}

/// Lets the menu bar, URL scheme and widgets choose the dashboard page.
@MainActor
final class DashboardNavigation: ObservableObject {
    static let shared = DashboardNavigation()
    @Published var selection: DashboardPage? = .overview
    @Published var processSortOrder = [KeyPathComparator(\ProcessUsage.cpuPercent, order: .reverse)]

    func sortProcesses(by sort: ProcessList.Sort) {
        switch sort {
        case .cpu: processSortOrder = [KeyPathComparator(\ProcessUsage.cpuPercent, order: .reverse)]
        case .memory: processSortOrder = [KeyPathComparator(\ProcessUsage.memory, order: .reverse)]
        }
    }
}

struct DashboardView: View {
    /// Offscreen captures can't draw the system's vibrant selection; the
    /// snapshot renderer sets this to draw a plain accent highlight instead.
    @MainActor static var isRenderingSnapshot = false

    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var navigation = DashboardNavigation.shared

    private var selection: DashboardPage? {
        get { navigation.selection }
        nonmutating set { navigation.selection = newValue }
    }

    private var sections: [PopoverSection] {
        settings.popoverOrder
            .compactMap(PopoverSection.init(rawValue:))
            .filter { SectionAvailability.isAvailable($0, store: store) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Self.isRenderingSnapshot ? .constant(nil) : $navigation.selection) {
                Label {
                    Text("Overview")
                } icon: {
                    IconBadge(symbol: "square.grid.2x2.fill", tint: .gray, size: 20)
                }
                .tag(DashboardPage.overview)
                .listRowBackground(snapshotHighlight(.overview))

                Label {
                    HStack {
                        Text("Processes")
                        Spacer()
                        Text(store.processes.isEmpty ? "" : "\(store.processes.count)")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    IconBadge(symbol: "list.bullet", tint: .indigo, size: 20)
                }
                .tag(DashboardPage.processes)
                .listRowBackground(snapshotHighlight(.processes))

                Section("Stats") {
                    ForEach(sections) { section in
                        Label {
                            HStack {
                                Text(section.label)
                                Spacer()
                                Text(sidebarValue(section))
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            IconBadge(symbol: section.metric.symbol, tint: section.metric.tint, size: 20)
                        }
                        .tag(DashboardPage.section(section))
                        .listRowBackground(snapshotHighlight(.section(section)))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            Group {
                switch selection ?? .overview {
                case .processes:
                    // The table scrolls itself and fills the window.
                    ProcessesPage(store: store)
                case .overview:
                    ScrollView {
                        OverviewPage(store: store, sections: sections) { selection = .section($0) }
                            .padding(20)
                            .frame(maxWidth: .infinity)
                    }
                case .section(let section):
                    ScrollView {
                        SectionView(section: section, store: store)
                            .environment(\.cardLayout, .expanded)
                            .frame(maxWidth: 860)
                            .padding(20)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle(title)
            .navigationSubtitle("\(SystemInfo.chipName) · \(ByteFormat.gigabytes(SystemInfo.physicalMemory)) · \(SystemInfo.osVersion)")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Picker("History", selection: $settings.graphHistoryMinutes) {
                        Text("5 min").tag(5)
                        Text("10 min").tag(10)
                        Text("30 min").tag(30)
                        Text("1 h").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .help("Graph history window")
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    @ViewBuilder
    private func snapshotHighlight(_ page: DashboardPage) -> some View {
        if Self.isRenderingSnapshot, (selection ?? .overview) == page {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.1))
                .padding(.horizontal, 10)
        }
    }

    private var title: String {
        switch selection ?? .overview {
        case .overview: return "Overview"
        case .processes: return "Processes"
        case .section(let section): return section.label
        }
    }

    private func sidebarValue(_ section: PopoverSection) -> String {
        switch section {
        case .cpu: return store.latestCPU.map { NumberFormat.percent($0.totalUsage) } ?? ""
        case .memory: return store.latestMemory.map { NumberFormat.percent($0.usedFraction) } ?? ""
        case .gpu: return store.latestGPU.map { NumberFormat.percent($0.utilization) } ?? ""
        case .temperatures: return store.latestSensors?.cpuTemperature.map(NumberFormat.celsius) ?? ""
        case .fans: return store.latestSensors?.fanRPM.max().map { $0 < 1 ? "Off" : "\(Int($0))" } ?? ""
        case .network: return store.latestNetwork.map { ByteFormat.rate($0.downBytesPerSec) } ?? ""
        case .disk: return store.latestDisk.map { ByteFormat.diskSize($0.freeBytes) } ?? ""
        case .battery: return store.latestBattery.map { NumberFormat.percent($0.level) } ?? ""
        case .bluetooth: return "\(store.bluetoothDevices.filter(\.isConnected).count)"
        }
    }
}

/// Glanceable rings across the top, then every section as a card.
private struct OverviewPage: View {
    @ObservedObject var store: StatsStore
    let sections: [PopoverSection]
    let open: (PopoverSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RingsRow(store: store, open: open)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 14) {
                ForEach(sections) { section in
                    SectionView(section: section, store: store)
                        .environment(\.cardLayout, .compact)
                        .environment(\.cardCollapsible, false)
                        .contextMenu {
                            Button("Show Details") { open(section) }
                        }
                }
            }
        }
        .frame(maxWidth: 1200)
    }
}

private struct RingsRow: View {
    @ObservedObject var store: StatsStore
    let open: (PopoverSection) -> Void

    private struct Ring: Identifiable {
        let id: String
        let section: PopoverSection
        let label: String
        let value: Double
        let text: String
        let tint: Color
    }

    private var rings: [Ring] {
        var rings: [Ring] = []
        if let cpu = store.latestCPU {
            rings.append(Ring(id: "cpu", section: .cpu, label: "CPU", value: cpu.totalUsage,
                              text: NumberFormat.percent(cpu.totalUsage), tint: Metric.cpu.tint))
        }
        if let memory = store.latestMemory {
            rings.append(Ring(id: "mem", section: .memory, label: "Memory", value: memory.usedFraction,
                              text: NumberFormat.percent(memory.usedFraction), tint: Metric.memory.tint))
        }
        if let gpu = store.latestGPU {
            rings.append(Ring(id: "gpu", section: .gpu, label: "GPU", value: gpu.utilization,
                              text: NumberFormat.percent(gpu.utilization), tint: Metric.gpu.tint))
        }
        if let temp = store.latestSensors?.cpuTemperature {
            rings.append(Ring(id: "temp", section: .temperatures, label: "CPU temp", value: min(temp / 105, 1),
                              text: "\(Int(temp.rounded()))°", tint: temperatureColor(temp)))
        }
        if let disk = store.latestDisk {
            rings.append(Ring(id: "disk", section: .disk, label: "Disk used", value: disk.usedFraction,
                              text: NumberFormat.percent(disk.usedFraction), tint: Metric.disk.tint))
        }
        if let battery = store.latestBattery {
            rings.append(Ring(id: "bat", section: .battery, label: "Battery", value: battery.level,
                              text: NumberFormat.percent(battery.level),
                              tint: batteryColor(level: battery.level, charging: battery.isCharging)))
        }
        return rings
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(rings) { ring in
                Button {
                    open(ring.section)
                } label: {
                    VStack(spacing: 8) {
                        RingGauge(value: ring.value, tint: ring.tint, lineWidth: 9) {
                            Text(ring.text)
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .frame(width: 86, height: 86)
                        Text(ring.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(ring.section.label) details")
                .accessibilityLabel("\(ring.label) \(ring.text)")
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 8)
        .background(CardBackground().environment(\.cardLayout, .expanded))
    }
}
