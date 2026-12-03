import SwiftUI

struct TemperaturesSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    private var sensors: SensorsSnapshot? { store.latestSensors }

    var body: some View {
        let cpu = sensors?.cpuTemperature
        MetricCard(metric: .temperature,
                   value: cpu.map(NumberFormat.celsius) ?? "--",
                   valueColor: cpu.map(temperatureColor) ?? .primary,
                   subtitle: store.sensorsSampler.cpuTemperatureSource,
                   collapseKey: PopoverSection.temperatures.rawValue) {
            TimeSeriesChart(series: series, window: settings.graphWindow, now: store.lastUpdate,
                            scale: .fitted(padding: 3, minimumSpan: 12),
                            format: NumberFormat.celsius, showsAxes: layout.showsAxes)
                .frame(height: layout.chartHeight)

            StatGrid(items: items, columns: 3)
        }
    }

    private var series: [ChartSeries] {
        var series = [ChartSeries(id: "cpu", label: "CPU", color: Metric.temperature.tint, points: store.cpuTempHistory)]
        if !store.gpuTempHistory.isEmpty {
            series.append(ChartSeries(id: "gpu", label: "GPU", color: SeriesColor.gpuTemperature,
                                      points: store.gpuTempHistory))
        }
        return series
    }

    private var items: [StatItem] {
        var items: [StatItem] = []
        if let cpu = sensors?.cpuTemperature {
            items.append(StatItem(label: "CPU die", value: NumberFormat.celsius(cpu), color: Metric.temperature.tint))
        }
        if let hottest = sensors?.cpuTemperatureMax {
            items.append(StatItem(label: "CPU hottest", value: NumberFormat.celsius(hottest),
                                  color: temperatureColor(hottest), help: "Hottest individual CPU die sensor"))
        }
        if let gpu = sensors?.gpuTemperature {
            items.append(StatItem(label: "GPU die", value: NumberFormat.celsius(gpu), color: SeriesColor.gpuTemperature))
        } else if store.sensorsSampler.hasGPUTemperatureSensors {
            items.append(StatItem(label: "GPU die", value: "Idle", color: SeriesColor.gpuTemperature,
                                  help: "The GPU's sensors are powered down while it is idle"))
        }
        if let battery = store.latestBattery?.temperature {
            items.append(StatItem(label: "Battery", value: NumberFormat.celsius(battery)))
        }
        let start = store.lastUpdate.addingTimeInterval(-settings.graphWindow)
        if let peak = store.cpuTempHistory.filter({ $0.date >= start }).map(\.value).max(), items.count < 3 {
            items.append(StatItem(label: "CPU peak", value: NumberFormat.celsius(peak)))
        }
        return items
    }
}

struct FansSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    private var sensors: SensorsSnapshot? { store.latestSensors }

    var body: some View {
        let fastest = sensors?.fanRPM.max()
        MetricCard(metric: .fan,
                   value: fastest.map { $0 < 1 ? "Off" : NumberFormat.rpm($0) } ?? "--",
                   subtitle: store.sensorsSampler.fanCount == 1 ? "1 fan" : "\(store.sensorsSampler.fanCount) fans",
                   collapseKey: PopoverSection.fans.rawValue) {
            if let sensors, !sensors.fanRPM.isEmpty {
                VStack(spacing: 7) {
                    ForEach(Array(sensors.fanRPM.enumerated()), id: \.offset) { index, rpm in
                        let maxRPM = index < sensors.fanMaxRPM.count ? sensors.fanMaxRPM[index] : 0
                        let minRPM = index < sensors.fanMinRPM.count ? sensors.fanMinRPM[index] : 0
                        HStack(spacing: 8) {
                            Text(sensors.fanRPM.count > 1 ? (index == 0 ? "Left" : index == 1 ? "Right" : "Fan \(index + 1)") : "Fan")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .leading)
                            CapsuleBar(value: maxRPM > 0 ? rpm / maxRPM : 0, tint: Metric.fan.tint, height: 6)
                            Text(rpm < 1 ? "Off" : NumberFormat.rpm(rpm))
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                        .help(maxRPM > 0
                              ? "Range \(NumberFormat.rpm(minRPM)) – \(NumberFormat.rpm(maxRPM))"
                              : "")
                    }
                }
                if layout == .expanded || store.fanHistory.contains(where: { $0.value > 0 }) {
                    let top = sensors.fanMaxRPM.max() ?? 0
                    TimeSeriesChart(series: [
                        ChartSeries(id: "fan", label: "Fan", color: Metric.fan.tint, points: store.fanHistory),
                    ], window: settings.graphWindow, now: store.lastUpdate,
                       scale: top > 0 ? .fixed(0...top) : .auto(minimumTop: 2000),
                       format: NumberFormat.rpm, showsAxes: layout.showsAxes)
                        .frame(height: layout == .expanded ? 150 : 40)
                }
            } else {
                EmptyHint(text: "Fan readings unavailable")
            }
        }
    }
}
