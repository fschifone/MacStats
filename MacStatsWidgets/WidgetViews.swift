import SwiftUI
import WidgetKit

/// Display-ready values for one stat, derived from the snapshot.
struct MetricReading {
    let metric: Metric
    var title: String { metric.title == "Temperatures" ? "Temperature" : metric.title }
    var value: String
    var unit: String = ""
    /// 0...1 for the gauge, nil when the stat has no natural maximum.
    var fraction: Double?
    var tint: Color
    var history: [Double]
    var historyMax: Double?
    var historyMin: Double = 0
    var secondaryHistory: [Double] = []
    var secondaryTint: Color = .orange
    var details: [(String, String)] = []
    var available = true
}

extension WidgetSnapshot {
    func reading(for stat: StatKind) -> MetricReading {
        switch stat {
        case .cpu:
            let usage = cpuUsage ?? 0
            return MetricReading(metric: .cpu, value: percentNumber(cpuUsage), unit: "%",
                                 fraction: usage, tint: loadColor(usage, base: Metric.cpu.tint),
                                 history: cpuHistory, historyMax: 1,
                                 details: [("User", cpuUser.map(NumberFormat.percent) ?? "--"),
                                           ("System", cpuSystem.map(NumberFormat.percent) ?? "--")],
                                 available: cpuUsage != nil)
        case .memory:
            let fraction = memoryFraction ?? 0
            return MetricReading(metric: .memory, value: percentNumber(memoryFraction), unit: "%",
                                 fraction: fraction,
                                 tint: memoryPressure >= 2 ? memoryPressureColor(memoryPressure) : Metric.memory.tint,
                                 history: memoryHistory, historyMax: 1,
                                 details: [("Used", memoryUsed.map(ByteFormat.gigabytes) ?? "--"),
                                           ("Pressure", memoryPressureLabel(memoryPressure))],
                                 available: memoryUsed != nil)
        case .gpu:
            let usage = gpuUsage ?? 0
            return MetricReading(metric: .gpu, value: percentNumber(gpuUsage), unit: "%",
                                 fraction: usage, tint: Metric.gpu.tint,
                                 history: gpuHistory, historyMax: 1,
                                 details: [("GPU die", gpuTemperature.map(NumberFormat.celsius) ?? "--")],
                                 available: gpuUsage != nil)
        case .network:
            return MetricReading(metric: .network, value: networkDown.map(ByteFormat.rate) ?? "--",
                                 fraction: nil, tint: SeriesColor.download,
                                 history: networkDownHistory, historyMax: nil,
                                 secondaryHistory: networkUpHistory, secondaryTint: SeriesColor.upload,
                                 details: [("Upload", networkUp.map(ByteFormat.rate) ?? "--"),
                                           ("Interface", networkInterface ?? "--")],
                                 available: networkDown != nil)
        case .disk:
            let used = diskUsedFraction ?? 0
            return MetricReading(metric: .disk, value: diskFree.map(ByteFormat.diskSize) ?? "--",
                                 fraction: used, tint: loadColor(used, base: Metric.disk.tint),
                                 history: [], historyMax: nil,
                                 details: [("Free of", diskTotal.map(ByteFormat.diskSize) ?? "--"),
                                           ("Used", NumberFormat.percent(used))],
                                 available: diskFree != nil)
        case .temperature:
            let temp = cpuTemperature
            return MetricReading(metric: .temperature, value: temp.map { "\(Int($0.rounded()))" } ?? "--", unit: "°C",
                                 fraction: temp.map { min($0 / 105, 1) },
                                 tint: temp.map(temperatureColor) ?? Metric.temperature.tint,
                                 history: temperatureHistory,
                                 historyMax: (temperatureHistory.filter(\.isFinite).max() ?? 60) + 4,
                                 historyMin: max(0, (temperatureHistory.filter(\.isFinite).min() ?? 30) - 4),
                                 details: [("GPU", gpuTemperature.map(NumberFormat.celsius) ?? "--"),
                                           ("Fan", fanRPM.map { $0 < 1 ? "Off" : NumberFormat.rpm($0) } ?? "--")],
                                 available: temp != nil)
        case .battery:
            let level = batteryLevel ?? 0
            let state = batteryCharging ? "Charging" : batteryOnAC ? "On power" : "On battery"
            return MetricReading(metric: .battery, value: percentNumber(batteryLevel), unit: "%",
                                 fraction: level, tint: batteryColor(level: level, charging: batteryCharging),
                                 history: batteryHistory, historyMax: 1,
                                 details: [("State", state),
                                           ("Time", batteryMinutes.map(DurationFormat.hoursMinutes) ?? "--")],
                                 available: batteryLevel != nil)
        }
    }

    private func percentNumber(_ fraction: Double?) -> String {
        fraction.map { "\(Int(($0 * 100).rounded()))" } ?? "--"
    }
}

// MARK: - Shared pieces

private struct WidgetHeader: View {
    let metric: Metric
    var title: String?
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: 6) {
            IconBadge(symbol: metric.symbol, tint: metric.tint, size: size)
                .widgetAccentable()
            Text(title ?? metric.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
    }
}

private struct BigValue: View {
    let value: String
    let unit: String
    var size: CGFloat = 34

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            if !unit.isEmpty {
                Text(unit)
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .contentTransition(.numericText())
    }
}

/// Shown instead of data when MacStats hasn't written recently.
private struct StaleOverlay: View {
    let entry: StatsEntry

    var body: some View {
        if entry.snapshot == nil {
            VStack(spacing: 6) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                Text("Open MacStats to start monitoring")
                    .font(.system(size: 11, weight: .medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}

private struct UpdatedFooter: View {
    let entry: StatsEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            HStack(spacing: 3) {
                if entry.isStale {
                    Image(systemName: "exclamationmark.circle")
                    Text("MacStats not running")
                } else {
                    Text(snapshot.date, style: .time)
                }
            }
            .font(.system(size: 9))
            .foregroundStyle(entry.isStale ? .orange : .secondary)
        }
    }
}

// MARK: - Stat widget

struct StatWidgetView: View {
    let entry: StatsEntry
    /// Lets the app render previews of a specific size.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                let reading = snapshot.reading(for: entry.stat)
                switch family {
                case .systemMedium: medium(reading)
                default: small(reading)
                }
            } else {
                StaleOverlay(entry: entry)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    private func small(_ r: MetricReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                WidgetHeader(metric: r.metric, title: r.title)
                Spacer(minLength: 0)
                if let fraction = r.fraction {
                    RingGauge(value: fraction, tint: r.tint, lineWidth: 4)
                        .frame(width: 22, height: 22)
                        .widgetAccentable()
                }
            }
            Spacer(minLength: 0)
            BigValue(value: r.value, unit: r.unit, size: r.unit.isEmpty ? 24 : 34)
            if let first = r.details.first {
                Text("\(first.0) \(first.1)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            chart(r)
                .frame(height: 30)
        }
    }

    private func medium(_ r: MetricReading) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                WidgetHeader(metric: r.metric, title: r.title)
                Spacer(minLength: 0)
                if let fraction = r.fraction {
                    RingGauge(value: fraction, tint: r.tint, lineWidth: 8) {
                        BigValue(value: r.value, unit: r.unit, size: 22)
                    }
                    .frame(width: 84, height: 84)
                    .widgetAccentable()
                } else {
                    BigValue(value: r.value, unit: r.unit, size: 24)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 110, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    ForEach(r.details, id: \.0) { detail in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(detail.0).font(.system(size: 9.5)).foregroundStyle(.secondary)
                            Text(detail.1).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                chart(r)
                    .frame(maxHeight: .infinity)
                HStack {
                    Text(entry.stat == .battery ? "Last 12 h" : "Last 10 min")
                    Spacer()
                    UpdatedFooter(entry: entry)
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func chart(_ r: MetricReading) -> some View {
        if r.metric == .disk, let fraction = r.fraction {
            VStack(alignment: .leading, spacing: 3) {
                Spacer(minLength: 0)
                CapsuleBar(value: fraction, tint: r.tint, height: 8)
                    .widgetAccentable()
            }
        } else if !r.secondaryHistory.isEmpty {
            let top = max(r.history.filter(\.isFinite).max() ?? 0, r.secondaryHistory.filter(\.isFinite).max() ?? 0, 1)
            ZStack {
                Sparkline(values: r.history, color: r.tint, maxValue: top * 1.1)
                Sparkline(values: r.secondaryHistory, color: r.secondaryTint, maxValue: top * 1.1, fill: false, lineWidth: 1.2)
            }
        } else if r.history.filter(\.isFinite).count < WidgetSnapshot.historyPoints / 4, let fraction = r.fraction {
            VStack(alignment: .leading, spacing: 3) {
                Spacer(minLength: 0)
                CapsuleBar(value: fraction, tint: r.tint, height: 8)
                    .widgetAccentable()
            }
        } else {
            Sparkline(values: r.history, color: r.tint, maxValue: r.historyMax, minValue: r.historyMin)
                .widgetAccentable()
        }
    }
}

// MARK: - Overview widget

struct OverviewWidgetView: View {
    let entry: StatsEntry
    /// Lets the app render previews of a specific size.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemLarge: large(snapshot)
                case .systemMedium: medium(snapshot)
                default: small(snapshot)
                }
            } else {
                StaleOverlay(entry: entry)
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    private func ringStats(_ s: WidgetSnapshot) -> [StatKind] {
        var stats: [StatKind] = [.cpu, .memory, .gpu]
        stats.append(s.batteryLevel != nil ? .battery : .disk)
        return stats
    }

    private func small(_ s: WidgetSnapshot) -> some View {
        let stats = ringStats(s)
        return VStack(spacing: 8) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(stats[(row * 2)..<(row * 2 + 2)], id: \.self) { stat in
                        miniRing(s.reading(for: stat), size: 52)
                    }
                }
            }
        }
    }

    private func medium(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(s.chipName).font(.system(size: 12, weight: .semibold))
                Spacer()
                UpdatedFooter(entry: entry)
            }
            HStack(spacing: 0) {
                ForEach(ringStats(s), id: \.self) { stat in
                    miniRing(s.reading(for: stat), size: 60)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 12) {
                Label {
                    Text(s.networkDown.map(ByteFormat.rate) ?? "--")
                } icon: {
                    Image(systemName: "arrow.down").foregroundStyle(SeriesColor.download)
                }
                Label {
                    Text(s.networkUp.map(ByteFormat.rate) ?? "--")
                } icon: {
                    Image(systemName: "arrow.up").foregroundStyle(SeriesColor.upload)
                }
                Spacer()
                if let temp = s.cpuTemperature {
                    Label(NumberFormat.celsius(temp), systemImage: "thermometer.medium")
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .labelStyle(CompactLabelStyle())
        }
    }

    private func large(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacStats").font(.system(size: 15, weight: .bold))
                    Text("\(s.chipName) · awake \(DurationFormat.compact(s.uptime))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                UpdatedFooter(entry: entry)
            }
            ForEach(largeRows(s), id: \.self) { stat in
                LargeRow(reading: s.reading(for: stat))
            }
            Spacer(minLength: 0)
        }
    }

    private func largeRows(_ s: WidgetSnapshot) -> [StatKind] {
        var rows: [StatKind] = [.cpu, .memory, .gpu, .network]
        if s.cpuTemperature != nil { rows.append(.temperature) }
        rows.append(s.batteryLevel != nil ? .battery : .disk)
        return rows
    }

    private func miniRing(_ r: MetricReading, size: CGFloat) -> some View {
        VStack(spacing: 3) {
            RingGauge(value: r.fraction ?? 0, tint: r.tint, lineWidth: size * 0.12) {
                Text(r.unit == "%" ? "\(r.value)%" : r.value + r.unit)
                    .font(.system(size: size * 0.24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .frame(width: size, height: size)
            .widgetAccentable()
            Text(r.metric == .memory ? "Mem" : r.title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct LargeRow: View {
    let reading: MetricReading

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(symbol: reading.metric.symbol, tint: reading.metric.tint, size: 22)
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                Text(reading.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(reading.value + (reading.unit == "°C" ? "°" : reading.unit))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 84, alignment: .leading)
            Group {
                if let fraction = reading.fraction,
                   reading.metric == .disk || reading.history.filter(\.isFinite).count < WidgetSnapshot.historyPoints / 4 {
                    CapsuleBar(value: fraction, tint: reading.tint, height: 8)
                } else if !reading.secondaryHistory.isEmpty {
                    let top = max(reading.history.filter(\.isFinite).max() ?? 0,
                                  reading.secondaryHistory.filter(\.isFinite).max() ?? 0, 1) * 1.1
                    ZStack {
                        Sparkline(values: reading.history, color: reading.tint, maxValue: top)
                        Sparkline(values: reading.secondaryHistory, color: reading.secondaryTint,
                                  maxValue: top, fill: false, lineWidth: 1.2)
                    }
                } else {
                    Sparkline(values: reading.history, color: reading.tint,
                              maxValue: reading.historyMax, minValue: reading.historyMin)
                }
            }
            .frame(height: 30)
            .widgetAccentable()
        }
        .frame(maxHeight: .infinity)
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// Subtle top-lit background in full color; transparent when the system
/// renders the widget vibrant on the desktop.
private struct WidgetBackground: View {
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if renderingMode == .fullColor {
            LinearGradient(colors: [Color(nsColor: .windowBackgroundColor),
                                    Color(nsColor: .underPageBackgroundColor)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            Color.clear
        }
    }
}
