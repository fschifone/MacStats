import SwiftUI

struct DiskSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    private var disk: DiskSnapshot? { store.latestDisk }

    var body: some View {
        MetricCard(metric: .disk,
                   value: disk.map { ByteFormat.diskSize($0.freeBytes) } ?? "--",
                   subtitle: disk.map { "free of \(ByteFormat.diskSize($0.totalBytes)) · \($0.volumeName)" },
                   collapseKey: PopoverSection.disk.rawValue) {
            if let disk {
                VStack(alignment: .leading, spacing: 4) {
                    CapsuleBar(value: disk.usedFraction, tint: loadColor(disk.usedFraction, base: Metric.disk.tint),
                               height: layout == .expanded ? 10 : 7)
                        .help("\(ByteFormat.diskSize(disk.usedBytes)) used of \(ByteFormat.diskSize(disk.totalBytes))")
                    HStack {
                        Text("\(ByteFormat.diskSize(disk.usedBytes)) used")
                        Spacer()
                        Text("\(NumberFormat.percent(disk.usedFraction)) full")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }

                TimeSeriesChart(series: [
                    ChartSeries(id: "read", label: "Read", color: SeriesColor.diskRead, points: store.diskReadHistory),
                    ChartSeries(id: "write", label: "Write", color: SeriesColor.diskWrite, points: store.diskWriteHistory,
                                mirrored: true),
                ], window: settings.graphWindow, now: store.lastUpdate,
                   scale: .auto(minimumTop: 100_000),
                   format: ByteFormat.rate, axisFormat: ByteFormat.shortRate,
                   showsAxes: layout.showsAxes)
                    .frame(height: layout == .expanded ? 150 : 44)

                StatGrid(items: [
                    StatItem(label: "Read", value: ByteFormat.rate(disk.readBytesPerSec), color: SeriesColor.diskRead),
                    StatItem(label: "Write", value: ByteFormat.rate(disk.writeBytesPerSec), color: SeriesColor.diskWrite),
                    StatItem(label: "Capacity", value: ByteFormat.diskSize(disk.totalBytes)),
                ], columns: 3)
            }
        }
    }
}
