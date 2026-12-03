import SwiftUI
import WidgetKit

// MARK: - Stat kinds

/// The stats a widget can show. A plain enum shared with the app (which
/// renders widget previews); the App Intents wrapper `WidgetMetric` lives
/// only in the widget extension, because registering the same intent types
/// in both bundles makes the system store the chosen value against the app's
/// copy, which the extension then can't decode.
enum StatKind: String, CaseIterable, Sendable {
    case cpu, memory, gpu, network, disk, temperature, battery

    var metric: Metric {
        switch self {
        case .cpu: return .cpu
        case .memory: return .memory
        case .gpu: return .gpu
        case .network: return .network
        case .disk: return .disk
        case .temperature: return .temperature
        case .battery: return .battery
        }
    }
}

// MARK: - Timeline

struct StatsEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var stat: StatKind = .cpu

    /// The app writes every few seconds; anything older than 10 minutes means
    /// MacStats isn't running.
    var isStale: Bool {
        guard let snapshot else { return true }
        return date.timeIntervalSince(snapshot.date) > 600
    }
}

// MARK: - Sample data for the gallery

extension WidgetSnapshot {
    static var sample: WidgetSnapshot {
        func wave(_ base: Double, _ amp: Double, _ phase: Double) -> [Double] {
            (0..<historyPoints).map { i in
                max(0, base + amp * sin(Double(i) / 4 + phase) + amp * 0.4 * sin(Double(i) / 1.7))
            }
        }
        var s = WidgetSnapshot(date: .now, chipName: "Apple M3 Pro")
        s.cpuUsage = 0.23; s.cpuUser = 0.15; s.cpuSystem = 0.08; s.coreCount = 12
        s.cpuHistory = wave(0.22, 0.1, 0)
        s.memoryUsed = 14_500_000_000; s.memoryTotal = 18 * 1_073_741_824
        s.memoryHistory = wave(0.72, 0.02, 1)
        s.gpuUsage = 0.12; s.gpuHistory = wave(0.12, 0.08, 2)
        s.networkDown = 1_400_000; s.networkUp = 180_000
        s.networkDownHistory = wave(900_000, 600_000, 0.5); s.networkUpHistory = wave(150_000, 90_000, 1.5)
        s.networkInterface = "Wi-Fi"
        s.diskFree = 412_000_000_000; s.diskTotal = 994_000_000_000; s.diskName = "Macintosh HD"
        s.cpuTemperature = 48; s.gpuTemperature = 44; s.temperatureHistory = wave(47, 3, 0.2)
        s.fanRPM = 0; s.fanMaxRPM = 5700
        s.batteryLevel = 0.82; s.batteryHistory = wave(0.86, 0.03, 0)
        s.uptime = 3 * 3600 + 1200
        return s
    }
}
