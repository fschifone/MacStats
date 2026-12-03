import SwiftUI

/// Visual identity of each stat domain: one tint and one SF Symbol, used
/// consistently by the popover, the dashboard and the widgets.
enum Metric: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu, memory, gpu, network, disk, temperature, fan, battery, bluetooth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .gpu: return "GPU"
        case .network: return "Network"
        case .disk: return "Disk"
        case .temperature: return "Temperatures"
        case .fan: return "Fans"
        case .battery: return "Battery"
        case .bluetooth: return "Bluetooth"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .gpu: return "cube.transparent"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .temperature: return "thermometer.medium"
        case .fan: return "fanblades"
        case .battery: return "battery.75percent"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: return .blue
        case .memory: return .green
        case .gpu: return .purple
        case .network: return .teal
        case .disk: return .indigo
        case .temperature: return .orange
        case .fan: return .cyan
        case .battery: return .green
        case .bluetooth: return .blue
        }
    }
}

/// Secondary series colors.
enum SeriesColor {
    static let download = Color.teal
    static let upload = Color.orange
    static let diskRead = Color.indigo
    static let diskWrite = Color.pink
    static let user = Color.blue
    static let system = Color.red
    static let performanceCore = Color.blue
    static let efficiencyCore = Color.mint
    static let gpuTemperature = Color.purple
}

/// Semantic color for a 0...1 load: calm tint below 70%, then amber, then red.
func loadColor(_ fraction: Double, base: Color) -> Color {
    switch fraction {
    case ..<0.7: return base
    case ..<0.9: return .orange
    default: return .red
    }
}

func batteryColor(level: Double, charging: Bool) -> Color {
    if charging { return .green }
    switch level {
    case ..<0.1: return .red
    case ..<0.2: return .orange
    default: return .green
    }
}

func temperatureColor(_ celsius: Double) -> Color {
    switch celsius {
    case ..<60: return .green
    case ..<80: return .orange
    default: return .red
    }
}

func memoryPressureColor(_ level: Int) -> Color {
    switch level {
    case 4...: return .red
    case 2...: return .orange
    default: return .green
    }
}

func memoryPressureLabel(_ level: Int) -> String {
    switch level {
    case 4...: return "Critical"
    case 2...: return "Warning"
    default: return "Normal"
    }
}
