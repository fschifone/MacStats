import SwiftUI

struct GPUSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    var body: some View {
        let gpu = store.latestGPU
        MetricCard(metric: .gpu,
                   value: gpu.map { NumberFormat.percent($0.utilization) } ?? "--",
                   valueColor: gpu.map { loadColor($0.utilization, base: .primary) } ?? .primary,
                   subtitle: "\(SystemInfo.chipName) GPU",
                   collapseKey: PopoverSection.gpu.rawValue) {
            TimeSeriesChart(series: [
                ChartSeries(id: "gpu", label: "Utilization", color: Metric.gpu.tint, points: store.gpuHistory),
            ], window: settings.graphWindow, now: store.lastUpdate, showsAxes: layout.showsAxes)
                .frame(height: layout.chartHeight)

            let window = store.gpuHistory.filter { $0.date >= store.lastUpdate.addingTimeInterval(-settings.graphWindow) }
            let values = window.map(\.value)
            StatGrid(items: [
                StatItem(label: "Average", value: values.isEmpty ? "--" : NumberFormat.percent(values.reduce(0, +) / Double(values.count))),
                StatItem(label: "Peak", value: values.max().map(NumberFormat.percent) ?? "--"),
                StatItem(label: "GPU die", value: store.latestSensors?.gpuTemperature.map(NumberFormat.celsius)
                         ?? (store.sensorsSampler.hasGPUTemperatureSensors ? "Idle" : "—")),
            ], columns: 3)
        }
    }
}
