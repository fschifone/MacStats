import SwiftUI

struct MemorySectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout
    @State private var hoveredSegment: String?

    private var memory: MemorySnapshot? { store.latestMemory }

    var body: some View {
        MetricCard(metric: .memory,
                   value: memory.map { ByteFormat.gigabytes($0.used) } ?? "--",
                   subtitle: memory.map {
                       "of \(ByteFormat.gigabytes($0.total)) · Pressure \(memoryPressureLabel($0.pressureLevel))"
                   },
                   collapseKey: PopoverSection.memory.rawValue) {
            let pressureTint = memory.map { $0.pressureLevel >= 2 ? memoryPressureColor($0.pressureLevel) : Metric.memory.tint }
                ?? Metric.memory.tint
            TimeSeriesChart(series: [
                ChartSeries(id: "used", label: "Used", color: pressureTint, points: store.memoryHistory),
            ], window: settings.graphWindow, now: store.lastUpdate, showsAxes: layout.showsAxes)
                .frame(height: layout.chartHeight)

            if let memory {
                VStack(alignment: .leading, spacing: 5) {
                    SegmentedBar(segments: segments(memory), height: layout == .expanded ? 10 : 8,
                                 hovered: $hoveredSegment)
                    HStack(spacing: 10) {
                        if let id = hoveredSegment, let segment = segments(memory).first(where: { $0.id == id }) {
                            LegendDot(color: segment.color, label: segment.label)
                        } else {
                            ForEach(segments(memory)) { segment in
                                LegendDot(color: segment.color, label: segment.id.capitalized)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                StatGrid(items: statItems(memory), columns: layout.statColumns)

                if settings.showTopProcesses || layout == .expanded {
                    ProcessList(processes: store.processes, sort: .memory,
                                limit: layout == .expanded ? 10 : 3)
                }
            }
        }
    }

    private func segments(_ memory: MemorySnapshot) -> [SegmentedBar.Segment] {
        let total = Double(max(memory.total, 1))
        func label(_ name: String, _ bytes: UInt64) -> String {
            "\(name) \(ByteFormat.gigabytes(bytes)) · \(NumberFormat.percent(Double(bytes) / total))"
        }
        return [
            .init(id: "app", label: label("App memory", memory.appMemory),
                  fraction: Double(memory.appMemory) / total, color: Metric.memory.tint),
            .init(id: "wired", label: label("Wired", memory.wired),
                  fraction: Double(memory.wired) / total, color: .yellow),
            .init(id: "compressed", label: label("Compressed", memory.compressed),
                  fraction: Double(memory.compressed) / total, color: .purple),
        ]
    }

    private func statItems(_ memory: MemorySnapshot) -> [StatItem] {
        var items = [
            StatItem(label: "App", value: ByteFormat.gigabytes(memory.appMemory)),
            StatItem(label: "Wired", value: ByteFormat.gigabytes(memory.wired)),
            StatItem(label: "Compressed", value: ByteFormat.gigabytes(memory.compressed)),
            StatItem(label: "Cached files", value: ByteFormat.gigabytes(memory.cachedFiles),
                     help: "File cache the system can reclaim instantly"),
            StatItem(label: "Swap used", value: ByteFormat.gigabytes(memory.swapUsed),
                     color: memory.swapUsed > 0 ? .orange : nil),
            StatItem(label: "Pressure", value: memoryPressureLabel(memory.pressureLevel),
                     color: memoryPressureColor(memory.pressureLevel)),
        ]
        if layout == .expanded {
            items.append(StatItem(label: "Available", value: ByteFormat.gigabytes(memory.available)))
            items.append(StatItem(label: "Free", value: ByteFormat.gigabytes(memory.free)))
        }
        return items
    }
}
