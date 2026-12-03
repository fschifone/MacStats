import SwiftUI

struct BluetoothSectionView: View {
    @ObservedObject var store: StatsStore
    @Environment(\.cardLayout) private var layout
    @State private var showDisconnected = false

    var body: some View {
        let connected = store.bluetoothDevices.filter(\.isConnected)
        let others = store.bluetoothDevices.filter { !$0.isConnected }
        MetricCard(metric: .bluetooth,
                   value: "\(connected.count)",
                   subtitle: connected.count == 1 ? "device connected" : "devices connected",
                   collapseKey: PopoverSection.bluetooth.rawValue) {
            VStack(spacing: 8) {
                if connected.isEmpty {
                    EmptyHint(text: "No devices connected")
                }
                ForEach(connected) { device in
                    DeviceRow(device: device)
                }
                if !others.isEmpty {
                    if showDisconnected || layout == .expanded {
                        ForEach(others) { device in
                            DeviceRow(device: device)
                        }
                    }
                    if layout == .compact {
                        Button {
                            withAnimation(.snappy) { showDisconnected.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Text(showDisconnected ? "Hide paired devices" : "\(others.count) paired, not connected")
                                Image(systemName: "chevron.down")
                                    .rotationEffect(.degrees(showDisconnected ? 180 : 0))
                            }
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct DeviceRow: View {
    let device: BluetoothDeviceInfo

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(device.isConnected ? Metric.bluetooth.tint : .secondary)
                .frame(width: 18)
            Text(device.name)
                .font(.system(size: 12))
                .foregroundStyle(device.isConnected ? .primary : .secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if device.leftPercent != nil || device.rightPercent != nil || device.casePercent != nil {
                HStack(spacing: 10) {
                    if let left = device.leftPercent { BatteryPill(label: "L", percent: left) }
                    if let right = device.rightPercent { BatteryPill(label: "R", percent: right) }
                    if let caseLevel = device.casePercent { BatteryPill(label: "Case", percent: caseLevel) }
                }
            } else if let percent = device.batteryPercent {
                BatteryPill(label: nil, percent: percent)
            } else {
                Text(device.isConnected ? "Connected" : "Not connected")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        let name = device.name.lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") || name.contains("headphone") || name.contains("buds") { return "headphones" }
        if name.contains("keyboard") || name.contains("keys") { return "keyboard" }
        if name.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if name.contains("mouse") || name.contains("mx ") { return "computermouse" }
        if name.contains("watch") { return "applewatch" }
        if name.contains("iphone") { return "iphone" }
        if name.contains("ipad") { return "ipad" }
        if name.contains("speaker") || name.contains("homepod") || name.contains("sonos") { return "hifispeaker" }
        if name.contains("controller") || name.contains("xbox") || name.contains("dualsense") { return "gamecontroller" }
        return "wave.3.right"
    }
}

/// Small battery glyph + percent, colored by level.
struct BatteryPill: View {
    let label: String?
    let percent: Int

    var body: some View {
        HStack(spacing: 3) {
            if let label {
                Text(label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(color, .secondary)
                .symbolRenderingMode(.palette)
            Text("\(percent)%")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
        }
        .help(label.map { "\($0): \(percent)%" } ?? "\(percent)%")
    }

    private var color: Color { percent <= 10 ? .red : percent <= 20 ? .orange : .green }

    private var symbol: String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
