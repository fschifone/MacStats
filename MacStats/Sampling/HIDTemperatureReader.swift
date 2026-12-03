import Foundation
import IOKit

// IOHIDEventSystem temperature API. These symbols are exported by IOKit but
// not declared in its public headers; they are the same per-die thermal
// sensors macOS's own thermal management reads.
private typealias HIDClient = OpaquePointer
@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> HIDClient?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ client: HIDClient, _ matching: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: HIDClient) -> CFArray?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: OpaquePointer, _ key: CFString) -> CFTypeRef?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: OpaquePointer, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: CFTypeRef, _ field: Int32) -> Double

/// CPU die temperatures from the Apple Silicon "PMU tdie" sensors.
///
/// The SMC's `Tp*` keys on recent chips mix per-core hotspot readings with
/// keys that aren't temperatures at all, so averaging them overstates the die
/// temperature by 15–25 °C. The PMU tdie sensors are the die thermal sensors
/// proper; MacStats reports their average and their maximum.
final class HIDTemperatureReader {
    private static let temperatureEventType: Int64 = 15
    private static let temperatureField = Int32(15 << 16)

    private let client: HIDClient?
    private let services: [AnyObject]

    init() {
        guard let client = IOHIDEventSystemClientCreate(kCFAllocatorDefault) else {
            self.client = nil
            services = []
            return
        }
        // Usage page 0xff00 / usage 5: Apple vendor temperature sensors.
        _ = IOHIDEventSystemClientSetMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        self.client = client
        let all = (IOHIDEventSystemClientCopyServices(client) as? [AnyObject]) ?? []
        services = all.filter { service in
            let pointer = OpaquePointer(Unmanaged.passUnretained(service).toOpaque())
            let name = IOHIDServiceClientCopyProperty(pointer, "Product" as CFString) as? String ?? ""
            return name.lowercased().contains("tdie")
        }
    }

    var isAvailable: Bool { !services.isEmpty }

    /// Average and hottest die temperature, or nil when no sensor answers.
    func sample() -> (average: Double, maximum: Double)? {
        guard client != nil else { return nil }
        var values: [Double] = []
        values.reserveCapacity(services.count)
        for service in services {
            let pointer = OpaquePointer(Unmanaged.passUnretained(service).toOpaque())
            guard let event = IOHIDServiceClientCopyEvent(pointer, Self.temperatureEventType, 0, 0)?
                .takeRetainedValue() else { continue }
            let value = IOHIDEventGetFloatValue(event, Self.temperatureField)
            if value > 10, value < 120 { values.append(value) }
        }
        guard let maximum = values.max() else { return nil }
        return (values.reduce(0, +) / Double(values.count), maximum)
    }
}
