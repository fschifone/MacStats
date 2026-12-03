import SwiftUI

struct BatterySectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    var body: some View {
        if let battery = store.latestBattery {
            let tint = batteryColor(level: battery.level, charging: battery.isCharging)
            MetricCard(metric: .battery,
                       value: NumberFormat.percent(battery.level),
                       valueColor: battery.level < 0.2 && !battery.onACPower ? tint : .primary,
                       subtitle: stateText(battery),
                       collapseKey: PopoverSection.battery.rawValue,
                       accessory: {
                           Picker("Graph window", selection: $settings.batteryGraphHours) {
                               Text("1h").tag(1)
                               Text("12h").tag(12)
                               Text("24h").tag(24)
                           }
                           .pickerStyle(.segmented)
                           .controlSize(.mini)
                           .labelsHidden()
                           .fixedSize()
                           .help("Battery graph window")
                       }) {
                TimeSeriesChart(series: [
                    ChartSeries(id: "level", label: "Charge", color: tint, points: store.batteryHistory),
                ], window: Double(settings.batteryGraphHours) * 3600, now: store.lastUpdate,
                   showsAxes: layout.showsAxes, maxPoints: 200)
                    .frame(height: layout.chartHeight)
                    .overlay {
                        if store.batteryHistory.count < 2 {
                            Text("Collecting history…")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }

                StatGrid(items: statItems(battery), columns: layout.statColumns)

                if let estimate = estimateText(battery) {
                    Label(estimate, systemImage: "clock")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .help("Estimated from the discharge rate measured over the last hour")
                }
            }
        }
    }

    private func stateText(_ battery: BatterySnapshot) -> String {
        var text = battery.stateLabel
        if let minutes = battery.minutesRemaining {
            text += battery.isCharging
                ? " · full in \(DurationFormat.hoursMinutes(minutes))"
                : " · \(DurationFormat.hoursMinutes(minutes)) left"
        } else if battery.isCharging || !battery.onACPower {
            text += " · estimating…"
        }
        return text
    }

    private func statItems(_ battery: BatterySnapshot) -> [StatItem] {
        var items: [StatItem] = []
        if let watts = battery.batteryWatts, abs(watts) >= 0.05 {
            items.append(StatItem(label: watts < 0 ? "Drawing" : "Charging at",
                                  value: NumberFormat.watts(abs(watts)),
                                  help: watts < 0 ? "Power drawn from the battery" : "Power flowing into the battery"))
        }
        if let adapter = battery.adapterWatts {
            items.append(StatItem(label: "Adapter", value: "\(Int(adapter)) W"))
        }
        if let health = battery.health {
            items.append(StatItem(label: "Health", value: NumberFormat.percent(health),
                                  color: health < 0.8 ? .orange : nil,
                                  help: "Maximum capacity relative to when new"))
        }
        if let cycles = battery.cycleCount {
            items.append(StatItem(label: "Cycles", value: "\(cycles)"))
        }
        if layout == .expanded {
            if let temperature = battery.temperature {
                items.append(StatItem(label: "Temperature", value: NumberFormat.celsius(temperature)))
            }
            if let maxCap = battery.maxCapacityMAh, let design = battery.designCapacityMAh {
                items.append(StatItem(label: "Capacity", value: "\(maxCap) / \(design) mAh"))
            }
        }
        return Array(items.prefix(layout == .expanded ? 8 : 3))
    }

    /// Runtime estimate from the discharge rate measured while the app has
    /// been running on battery power.
    private func estimateText(_ battery: BatterySnapshot) -> String? {
        guard !battery.onACPower, !battery.isCharging, let rate = dischargeRatePerSecond() else { return nil }
        let fullCharge = Int(1.0 / rate / 60)
        var text = "About \(DurationFormat.hoursMinutes(fullCharge)) on a full charge at this rate"
        if battery.minutesRemaining == nil {
            text = "Est. \(DurationFormat.hoursMinutes(Int(battery.level / rate / 60))) left · " + text
        }
        return text
    }

    private func dischargeRatePerSecond() -> Double? {
        // Only the time on battery counts (since unplugging, at most 1 h).
        let windowStart = max(Date().addingTimeInterval(-3600), store.onBatterySince ?? .distantPast)
        let points = store.batteryHistory.filter { $0.date >= windowStart }
        // Only consider the trailing run of monotonically falling points, so
        // a recent charge doesn't skew the rate.
        var run: [HistoryPoint] = []
        for point in points.reversed() {
            if let last = run.last, point.value < last.value - 0.002 { break }
            run.append(point)
        }
        guard let newest = run.first, let oldest = run.last else { return nil }
        let elapsed = newest.date.timeIntervalSince(oldest.date)
        let drained = oldest.value - newest.value
        guard elapsed >= 300, drained > 0.001 else { return nil }
        return drained / elapsed
    }
}
