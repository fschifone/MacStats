import AppKit
import SwiftUI

struct CPUSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    private var cpu: CPUSnapshot? { store.latestCPU }

    var body: some View {
        let p = store.cpuSampler.performanceCoreCount
        let e = store.cpuSampler.efficiencyCoreCount
        let cores = cpu?.perCoreUsage.count ?? (p + e)
        MetricCard(metric: .cpu,
                   value: cpu.map { NumberFormat.percent($0.totalUsage) } ?? "--",
                   valueColor: cpu.map { loadColor($0.totalUsage, base: .primary) } ?? .primary,
                   subtitle: "\(SystemInfo.chipName) · \(cores) cores" + (p > 0 && e > 0 ? " (\(p)P + \(e)E)" : ""),
                   collapseKey: PopoverSection.cpu.rawValue) {
            TimeSeriesChart(series: [
                ChartSeries(id: "total", label: "Total", color: Metric.cpu.tint, points: store.cpuHistory),
                ChartSeries(id: "system", label: "System", color: SeriesColor.system, points: store.cpuSystemHistory),
            ], window: settings.graphWindow, now: store.lastUpdate, showsAxes: layout.showsAxes)
                .frame(height: layout.chartHeight)

            if let cpu {
                StatGrid(items: statItems(cpu), columns: layout.statColumns)

                PerCoreBars(usage: cpu.perCoreUsage,
                            isEfficiency: cpu.perCoreUsage.indices.map(store.cpuSampler.isEfficiencyCore))
                    .frame(height: layout == .expanded ? 90 : 48)

                if settings.showTopProcesses || layout == .expanded {
                    ProcessList(processes: store.processes, sort: .cpu,
                                limit: layout == .expanded ? 10 : 3)
                }
            }
        }
    }
}

extension CPUSectionView {
    func statItems(_ cpu: CPUSnapshot) -> [StatItem] {
        let load = cpu.loadAverages.isEmpty ? [cpu.loadAverage] : cpu.loadAverages
        var items = [
            StatItem(label: "User", value: NumberFormat.percent(cpu.userUsage), color: Metric.cpu.tint),
            StatItem(label: "System", value: NumberFormat.percent(cpu.systemUsage), color: SeriesColor.system),
        ]
        if layout == .expanded {
            items.append(StatItem(label: "Idle", value: NumberFormat.percent(1 - cpu.totalUsage)))
        }
        items.append(StatItem(label: layout == .expanded ? "Load (1 · 5 · 15 min)" : "Load average",
                              value: (layout == .expanded ? load : [load[0]])
                                .map { String(format: "%.2f", $0) }.joined(separator: " · "),
                              help: "Load average over 1, 5 and 15 minutes: "
                                + load.map { String(format: "%.2f", $0) }.joined(separator: ", ")))
        return items
    }
}

/// Usage bars per core, grouped into efficiency and performance clusters
/// whose widths are proportional to their core counts.
struct PerCoreBars: View {
    let usage: [Double]
    let isEfficiency: [Bool]

    @State private var hoveredIndex: Int?

    private var efficiencyIndices: [Int] { usage.indices.filter { isEfficiency[safe: $0] ?? false } }
    private var performanceIndices: [Int] { usage.indices.filter { !(isEfficiency[safe: $0] ?? false) } }

    var body: some View {
        let e = efficiencyIndices
        let p = performanceIndices
        let spacing: CGFloat = 12
        GeometryReader { geo in
            let available = geo.size.width - (e.isEmpty || p.isEmpty ? 0 : spacing)
            let unit = available / CGFloat(max(1, usage.count))
            HStack(alignment: .bottom, spacing: spacing) {
                if !e.isEmpty {
                    cluster(title: "Efficiency", indices: e, color: SeriesColor.efficiencyCore)
                        .frame(width: unit * CGFloat(e.count))
                }
                if !p.isEmpty {
                    cluster(title: e.isEmpty ? "Cores" : "Performance", indices: p, color: SeriesColor.performanceCore)
                        .frame(width: unit * CGFloat(p.count))
                }
            }
        }
    }

    private func cluster(title: String, indices: [Int], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let hoveredIndex, indices.contains(hoveredIndex) {
                    Text("\(coreName(hoveredIndex)) \(NumberFormat.percent(usage[hoveredIndex]))")
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                } else {
                    let avg = indices.map { usage[$0] }.reduce(0, +) / Double(max(1, indices.count))
                    Text(NumberFormat.percent(avg))
                }
            }
            .font(.system(size: 9.5))
            .monospacedDigit()
            .foregroundStyle(.secondary)

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(indices, id: \.self) { index in
                    let value = usage[index]
                    let isHovered = hoveredIndex == index
                    GeometryReader { geo in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Color.primary.opacity(isHovered ? 0.14 : 0.07))
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(color.gradient)
                                .frame(height: max(2, geo.size.height * value))
                        }
                    }
                    .contentShape(Rectangle())
                    .help("\(coreName(index)): \(NumberFormat.percent(value))")
                    .onHover { hovering in
                        if hovering { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                    }
                    .animation(.smooth(duration: 0.35), value: value)
                }
            }
        }
    }

    private func coreName(_ index: Int) -> String {
        if let position = efficiencyIndices.firstIndex(of: index) { return "E\(position + 1)" }
        return "P\((performanceIndices.firstIndex(of: index) ?? 0) + 1)"
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Top processes by CPU or memory with their app icons. Each row can quit
/// its process (after confirmation); "Show All" opens the full list.
struct ProcessList: View {
    enum Sort { case cpu, memory }

    let processes: [ProcessUsage]
    let sort: Sort
    var limit = 5

    @Environment(\.cardLayout) private var layout

    private var top: [ProcessUsage] {
        let sorted: [ProcessUsage]
        switch sort {
        case .cpu: sorted = processes.sorted { $0.cpuPercent > $1.cpuPercent }
        case .memory: sorted = processes.sorted { $0.memory > $1.memory }
        }
        return Array(sorted.prefix(limit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout == .expanded ? 6 : 4) {
            HStack {
                Text(sort == .cpu ? "Top processes" : "Top memory")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show All") {
                    NotificationCenter.default.post(name: .macStatsClosePopover, object: nil)
                    DashboardNavigation.shared.sortProcesses(by: sort)
                    DashboardWindowController.shared.show(page: .processes)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tint)
                .help("List every process, with running time and Quit")
            }
            if processes.isEmpty {
                ForEach(0..<min(limit, 3), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.05)).frame(height: 14)
                }
            } else {
                let maxValue = top.map(value).max() ?? 1
                ForEach(top) { process in
                    ProcessRow(process: process, sort: sort,
                               fraction: maxValue > 0 ? value(process) / maxValue : 0)
                }
            }
        }
        // Rows reorder every sample; animating that just looks jittery.
        .transaction { $0.animation = nil }
    }

    private func value(_ process: ProcessUsage) -> Double {
        sort == .cpu ? process.cpuPercent : Double(process.memory)
    }
}

private struct ProcessRow: View {
    let process: ProcessUsage
    let sort: ProcessList.Sort
    let fraction: Double

    @Environment(\.cardLayout) private var layout
    @State private var hovered = false

    private var canQuit: Bool { ProcessTerminator.canQuit(process) }

    var body: some View {
        HStack(spacing: 7) {
            ProcessIcon(path: process.bundlePath)
                .frame(width: layout == .expanded ? 18 : 14, height: layout == .expanded ? 18 : 14)
            Text(process.name)
                .font(.system(size: layout == .expanded ? 12 : 11))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if layout == .expanded {
                if let running = process.runningTime() {
                    Text(DurationFormat.runtime(running))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 56, alignment: .trailing)
                }
                CapsuleBar(value: fraction,
                           tint: sort == .cpu ? Metric.cpu.tint : Metric.memory.tint, height: 4,
                           animated: false)
                    .frame(width: 80)
            }
            Text(formatted)
                .font(.system(size: layout == .expanded ? 12 : 11, weight: .medium))
                .monospacedDigit()
                .frame(minWidth: 52, alignment: .trailing)
            Button {
                ProcessTerminator.confirmQuit(process)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: layout == .expanded ? 12 : 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(hovered && canQuit ? 1 : 0)
            .disabled(!canQuit)
            .help("Quit \(process.name)…")
            .accessibilityLabel("Quit \(process.name)")
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .contextMenu {
            Button("Quit “\(process.name)”…") { ProcessTerminator.confirmQuit(process) }
                .disabled(!canQuit)
        }
    }

    private var tooltip: String {
        var text = "\(process.name) — pid \(process.pid)"
        if let running = process.runningTime() { text += ", running for \(DurationFormat.runtime(running))" }
        return text
    }

    private var formatted: String {
        switch sort {
        case .cpu: return String(format: "%.1f%%", process.cpuPercent)
        case .memory: return ByteFormat.memory(process.memory)
        }
    }
}

/// App icon for a process (cached), or a generic executable icon.
struct ProcessIcon: View {
    let path: String?

    private static var cache: [String: NSImage] = [:]
    private static let generic: NSImage = {
        NSWorkspace.shared.icon(for: .unixExecutable)
    }()

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }

    private var icon: NSImage { Self.image(for: path) }

    static func image(for path: String?) -> NSImage {
        guard let path else { return generic }
        if let cached = cache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}
