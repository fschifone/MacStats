import Foundation
import os

/// Everything the desktop widgets display, written by the app and read by
/// the (sandboxed) widget extension. Histories are evenly resampled over the
/// last `historyWindow` seconds; NaN marks a gap.
struct WidgetSnapshot: Codable, Sendable {
    static let historyPoints = 40
    static let historyWindow: TimeInterval = 10 * 60

    var date: Date
    var chipName: String

    var cpuUsage: Double?
    var cpuUser: Double?
    var cpuSystem: Double?
    var cpuHistory: [Double] = []
    var coreCount: Int = 0

    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var memoryPressure: Int = 1
    var memoryHistory: [Double] = []

    var gpuUsage: Double?
    var gpuHistory: [Double] = []

    var networkDown: Double?
    var networkUp: Double?
    var networkDownHistory: [Double] = []
    var networkUpHistory: [Double] = []
    var networkInterface: String?

    var diskFree: UInt64?
    var diskTotal: UInt64?
    var diskName: String?

    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var temperatureHistory: [Double] = []

    var fanRPM: Double?
    var fanMaxRPM: Double?

    var batteryLevel: Double?
    var batteryCharging = false
    var batteryOnAC = false
    var batteryMinutes: Int?
    var batteryHistory: [Double] = []

    var uptime: TimeInterval = 0

    var memoryFraction: Double? {
        guard let used = memoryUsed, let total = memoryTotal, total > 0 else { return nil }
        return Double(used) / Double(total)
    }

    var diskUsedFraction: Double? {
        guard let free = diskFree, let total = diskTotal, total > 0 else { return nil }
        return Double(total - min(free, total)) / Double(total)
    }
}

/// Location of the files shared between the app and the widget extension:
/// ~/Library/Application Support/MacStats in the *real* home folder (the
/// sandboxed extension reads it through a read-only file exception, which
/// avoids needing a provisioned App Group for locally signed builds).
enum SharedStorage {
    static var directory: URL {
        realHome
            .appendingPathComponent("Library/Application Support/MacStats", isDirectory: true)
    }

    static var widgetSnapshotURL: URL { directory.appendingPathComponent("widget-snapshot.json") }
    static var batteryHistoryURL: URL { directory.appendingPathComponent("battery-history.json") }

    private static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private static let log = Logger(subsystem: "com.fabrizio.MacStats", category: "widgets")

    static func readSnapshot() -> WidgetSnapshot? {
        let data: Data
        do {
            data = try Data(contentsOf: widgetSnapshotURL)
        } catch {
            log.error("Cannot read widget snapshot: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        do {
            let snapshot = try decoder.decode(WidgetSnapshot.self, from: data)
            log.debug("Loaded widget snapshot, \(Int(Date().timeIntervalSince(snapshot.date)), privacy: .public)s old")
            return snapshot
        } catch {
            log.error("Cannot decode widget snapshot: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func write(_ snapshot: WidgetSnapshot) {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: widgetSnapshotURL, options: .atomic)
    }
}
