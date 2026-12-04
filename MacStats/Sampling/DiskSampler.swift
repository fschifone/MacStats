import Foundation
import IOKit

struct DiskSnapshot {
    var volumeName: String
    var totalBytes: UInt64
    var freeBytes: UInt64
    var readBytesPerSec: Double
    var writeBytesPerSec: Double

    var usedBytes: UInt64 { totalBytes > freeBytes ? totalBytes - freeBytes : 0 }
    var usedFraction: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0 }
}

/// Free space from the root volume; read/write throughput summed over all
/// IOBlockStorageDriver instances (tick deltas).
///
/// The "available for important usage" figure (the one Finder shows) takes
/// 35–180 ms to compute because the system tallies purgeable space, so it is
/// refreshed off the main thread every few seconds and cached; only the
/// cheap throughput counters are read on every sample. Call `sample()` from
/// the main thread.
final class DiskSampler {
    private struct Capacity: Sendable {
        var name: String
        var total: UInt64
        var free: UInt64
    }

    private static let capacityInterval: TimeInterval = 10

    private var previousRead: UInt64?
    private var previousWrite: UInt64?
    private var previousDate: Date?
    private var capacity: Capacity?
    private var capacityDate: Date?
    private var isRefreshingCapacity = false

    func sample() -> DiskSnapshot? {
        let now = Date()
        if capacity == nil {
            // First sample (at launch): read synchronously so there is a
            // value to show straight away.
            capacity = Self.readCapacity()
            capacityDate = now
        } else if !isRefreshingCapacity,
                  capacityDate.map({ now.timeIntervalSince($0) >= Self.capacityInterval }) ?? true {
            isRefreshingCapacity = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let fresh = Self.readCapacity()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.capacity = fresh
                    self.capacityDate = Date()
                    self.isRefreshingCapacity = false
                }
            }
        }

        let (read, write) = Self.blockStorageTotals()
        var readRate = 0.0
        var writeRate = 0.0
        if let previousRead, let previousWrite, let previousDate {
            let elapsed = now.timeIntervalSince(previousDate)
            if elapsed > 0.1, read >= previousRead, write >= previousWrite {
                readRate = Double(read - previousRead) / elapsed
                writeRate = Double(write - previousWrite) / elapsed
            }
        }
        previousRead = read
        previousWrite = write
        previousDate = now

        return DiskSnapshot(volumeName: capacity?.name ?? "Macintosh HD",
                            totalBytes: capacity?.total ?? 0,
                            freeBytes: capacity?.free ?? 0,
                            readBytesPerSec: readRate,
                            writeBytesPerSec: writeRate)
    }

    private static func readCapacity() -> Capacity {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeNameKey,
        ])
        return Capacity(name: values?.volumeName ?? "Macintosh HD",
                        total: UInt64(values?.volumeTotalCapacity ?? 0),
                        free: UInt64(values?.volumeAvailableCapacityForImportantUsage ?? 0))
    }

    private static func blockStorageTotals() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var write: UInt64 = 0
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let statsRef = IORegistryEntryCreateCFProperty(entry,
                                                                 "Statistics" as CFString,
                                                                 kCFAllocatorDefault,
                                                                 0),
                  let stats = statsRef.takeRetainedValue() as? [String: Any] else { continue }
            read += (stats["Bytes (Read)"] as? UInt64) ?? 0
            write += (stats["Bytes (Write)"] as? UInt64) ?? 0
        }
        return (read, write)
    }
}
