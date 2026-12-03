import Foundation

struct SensorsSnapshot {
    /// RPM per fan, empty on fanless machines.
    var fanRPM: [Double]
    /// Per-fan minimum/maximum rpm (same order as fanRPM), when reported.
    var fanMinRPM: [Double] = []
    var fanMaxRPM: [Double] = []
    /// Average CPU die temperature.
    var cpuTemperature: Double?
    /// Hottest CPU die sensor, when per-sensor readings are available.
    var cpuTemperatureMax: Double?
    var gpuTemperature: Double?
}

/// Fan speeds and die temperatures via the SMC.
///
/// Apple Silicon exposes temperature sensors under model-specific keys, so
/// instead of a hardcoded list we enumerate all keys once and keep those that
/// look like CPU ("Tp*") and GPU ("Tg*") temperature sensors, then average
/// the plausible readings each tick.
final class SensorsSampler {
    private let smc: SMCClient?
    private let cpuTempKeys: [String]
    private let gpuTempKeys: [String]
    let fanCount: Int
    /// Static fan limits read once at startup.
    private var fanLimits: [Int: (min: Double, max: Double)] = [:]

    private let hidTemperatures = HIDTemperatureReader()

    var hasTemperatures: Bool { hidTemperatures.isAvailable || !cpuTempKeys.isEmpty || !gpuTempKeys.isEmpty }

    var hasGPUTemperatureSensors: Bool { !gpuTempKeys.isEmpty }

    /// Where the CPU temperature comes from, for the UI.
    var cpuTemperatureSource: String {
        hidTemperatures.isAvailable ? "Average of the CPU die sensors" : "Average of the SMC CPU sensors"
    }

    init() {
        smc = SMCClient()
        guard let smc else {
            cpuTempKeys = []
            gpuTempKeys = []
            fanCount = 0
            return
        }

        var cpuKeys: [String] = []
        var gpuKeys: [String] = []
        for index in 0..<smc.keyCount {
            guard let key = smc.key(atIndex: index) else { continue }
            if key.hasPrefix("Tp") {
                cpuKeys.append(key)
            } else if key.hasPrefix("Tg") {
                gpuKeys.append(key)
            }
        }
        // Keep every readable key: power-gated sensors (an idle GPU) return
        // junk for a while, so plausibility is checked per sample instead of
        // once at launch, which used to drop them until the next relaunch.
        cpuTempKeys = cpuKeys.filter { smc.read(key: $0)?.doubleValue != nil }
        gpuTempKeys = gpuKeys.filter { smc.read(key: $0)?.doubleValue != nil }

        if let value = smc.read(key: "FNum")?.doubleValue {
            fanCount = Int(value)
        } else {
            fanCount = 0
        }
        for fan in 0..<fanCount {
            let low = smc.read(key: "F\(fan)Mn")?.doubleValue ?? 0
            let high = smc.read(key: "F\(fan)Mx")?.doubleValue ?? 0
            if high > 0, high < 20000 { fanLimits[fan] = (max(0, low), high) }
        }
    }

    func sample() -> SensorsSnapshot? {
        let die = hidTemperatures.sample()
        guard let smc else {
            guard let die else { return nil }
            return SensorsSnapshot(fanRPM: [], cpuTemperature: die.average, cpuTemperatureMax: die.maximum)
        }

        var fans: [Double] = []
        var mins: [Double] = []
        var maxes: [Double] = []
        for fan in 0..<fanCount {
            if let rpm = smc.read(key: "F\(fan)Ac")?.doubleValue, rpm >= 0, rpm < 20000 {
                fans.append(rpm)
                mins.append(fanLimits[fan]?.min ?? 0)
                maxes.append(fanLimits[fan]?.max ?? 0)
            }
        }

        // Prefer the PMU die sensors; the SMC Tp* average is a fallback for
        // chips without them (it overstates die temperature on M4).
        return SensorsSnapshot(fanRPM: fans,
                               fanMinRPM: mins,
                               fanMaxRPM: maxes,
                               cpuTemperature: die?.average ?? average(of: cpuTempKeys, from: smc),
                               cpuTemperatureMax: die?.maximum,
                               gpuTemperature: average(of: gpuTempKeys, from: smc))
    }

    private func average(of keys: [String], from smc: SMCClient) -> Double? {
        let values = keys.compactMap { key -> Double? in
            let value = smc.read(key: key)?.doubleValue
            return Self.plausibleTemperature(value) ? value : nil
        }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func plausibleTemperature(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value > 10 && value < 120
    }
}
