import Foundation
import IOKit
import IOKit.ps

struct BatterySnapshot {
    /// 0...1
    var level: Double
    var isCharging: Bool
    var onACPower: Bool
    /// Minutes to empty (on battery) or to full (charging); nil when unknown.
    var minutesRemaining: Int?
    var cycleCount: Int?
    /// 0...1, current max capacity vs design capacity.
    var health: Double?
    /// The system considers the battery full (kIOPSIsChargedKey).
    var isCharged = false
    /// Power flowing into (+) or out of (−) the battery, in watts.
    var batteryWatts: Double?
    /// Rated wattage of the connected power adapter.
    var adapterWatts: Double?
    /// Battery cell temperature in °C.
    var temperature: Double?
    var maxCapacityMAh: Int?
    var designCapacityMAh: Int?

    var stateLabel: String {
        if isCharging { return "Charging" }
        if onACPower { return isCharged || level >= 0.995 ? "Fully charged" : "Not charging" }
        return "On battery"
    }
}

final class BatterySampler {
    /// False on desktops; checked once at startup.
    let hasBattery: Bool

    init() {
        hasBattery = Self.internalBatteryDescription() != nil
    }

    func sample() -> BatterySnapshot? {
        guard hasBattery, let description = Self.internalBatteryDescription() else { return nil }

        let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
        let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
        let isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
        let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

        var minutes: Int?
        let timeKey = isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
        if let time = description[timeKey] as? Int, time > 0 {
            minutes = time
        }

        var snapshot = BatterySnapshot(level: max > 0 ? Double(current) / Double(max) : 0,
                                       isCharging: isCharging,
                                       onACPower: onAC,
                                       minutesRemaining: minutes)
        snapshot.isCharged = description[kIOPSIsChargedKey] as? Bool ?? false

        if let battery = Self.smartBatteryProperties() {
            snapshot.cycleCount = battery["CycleCount"] as? Int
            let maxCapacity = (battery["AppleRawMaxCapacity"] as? Int)
                ?? (battery["NominalChargeCapacity"] as? Int)
            let design = battery["DesignCapacity"] as? Int
            snapshot.maxCapacityMAh = maxCapacity
            snapshot.designCapacityMAh = design
            if let maxCapacity, let design, design > 0 {
                snapshot.health = Double(maxCapacity) / Double(design)
            }
            // Discharge current arrives as a wrapped unsigned 64-bit value
            // (> Int.max), which `as? Int` rejects; int64Value reinterprets it.
            if let millivolts = (battery["Voltage"] as? NSNumber)?.int64Value,
               let milliamps = ((battery["InstantAmperage"] ?? battery["Amperage"]) as? NSNumber)?.int64Value {
                let amps = Double(milliamps) / 1000
                let watts = Double(millivolts) / 1000 * amps
                if abs(watts) < 300 { snapshot.batteryWatts = watts }
            }
            if let raw = battery["Temperature"] as? Int, raw > 0 {
                let celsius = Double(raw) / 100
                if celsius > 0, celsius < 80 { snapshot.temperature = celsius }
            }
        }
        if onAC, let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let watts = adapter[kIOPSPowerAdapterWattsKey] as? Int, watts > 0 {
            snapshot.adapterWatts = Double(watts)
        }
        return snapshot
    }

    private static func internalBatteryDescription() -> [String: Any]? {
        guard let infoRef = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(infoRef)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(infoRef, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            if description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType {
                return description
            }
        }
        return nil
    }

    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var propertiesRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let properties = propertiesRef?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return properties
    }
}
