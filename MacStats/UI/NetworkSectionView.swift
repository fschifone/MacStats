import SwiftUI

struct NetworkSectionView: View {
    @ObservedObject var store: StatsStore
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.cardLayout) private var layout

    private var network: NetworkSnapshot? { store.latestNetwork }

    var body: some View {
        MetricCard(metric: .network,
                   value: "",
                   subtitle: interfaceText,
                   collapseKey: PopoverSection.network.rawValue,
                   accessory: { RateStack(down: network?.downBytesPerSec, up: network?.upBytesPerSec) }) {
            TimeSeriesChart(series: [
                ChartSeries(id: "down", label: "Download", color: SeriesColor.download, points: store.networkDownHistory),
                ChartSeries(id: "up", label: "Upload", color: SeriesColor.upload, points: store.networkUpHistory,
                            mirrored: true),
            ], window: settings.graphWindow, now: store.lastUpdate,
               scale: .auto(minimumTop: 10_000),
               format: ByteFormat.rate, axisFormat: ByteFormat.shortRate,
               showsAxes: layout.showsAxes)
                .frame(height: layout.chartHeight + (layout == .compact ? 8 : 0))

            if let network {
                StatGrid(items: [
                    StatItem(label: "Download", value: ByteFormat.rate(network.downBytesPerSec), color: SeriesColor.download),
                    StatItem(label: "Upload", value: ByteFormat.rate(network.upBytesPerSec), color: SeriesColor.upload),
                    StatItem(label: "IP address", value: network.ipv4Address ?? "—"),
                    StatItem(label: "Received", value: ByteFormat.total(network.totalDownBytes),
                             help: "Downloaded since MacStats started"),
                    StatItem(label: "Sent", value: ByteFormat.total(network.totalUpBytes),
                             help: "Uploaded since MacStats started"),
                    StatItem(label: "Peak (window)", value: ByteFormat.rate(peak),
                             help: "Highest download rate in the visible window"),
                ].prefix(layout == .expanded ? 6 : 3).map { $0 }, columns: layout.statColumns)
            }
        }
    }

    private var interfaceText: String {
        guard let network, !network.primaryInterface.isEmpty else { return "Not connected" }
        if let name = network.interfaceDisplayName {
            return "\(name) (\(network.primaryInterface))"
        }
        return network.primaryInterface
    }

    private var peak: Double {
        let start = store.lastUpdate.addingTimeInterval(-settings.graphWindow)
        return store.networkDownHistory.filter { $0.date >= start }.map(\.value).max() ?? 0
    }
}

/// Stacked colored ↓/↑ rates for card headers.
struct RateStack: View {
    let down: Double?
    let up: Double?
    var downLabel = "arrow.down"
    var upLabel = "arrow.up"
    var downColor = SeriesColor.download
    var upColor = SeriesColor.upload

    @Environment(\.cardLayout) private var layout

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            row(symbol: downLabel, value: down, color: downColor)
            row(symbol: upLabel, value: up, color: upColor)
        }
    }

    private func row(symbol: String, value: Double?, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(value.map(ByteFormat.rate) ?? "--")
                .font(.system(size: layout == .expanded ? 14 : 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
        }
    }
}
