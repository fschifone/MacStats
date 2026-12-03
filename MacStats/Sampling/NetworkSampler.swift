import Darwin
import Foundation
import SystemConfiguration

struct NetworkSnapshot {
    var downBytesPerSec: Double
    var upBytesPerSec: Double
    /// BSD name of the interface carrying the default route, e.g. "en0".
    var primaryInterface: String
    /// User-facing name of that interface, e.g. "Wi-Fi".
    var interfaceDisplayName: String?
    var ipv4Address: String?
    /// Bytes moved since MacStats started.
    var totalDownBytes: UInt64
    var totalUpBytes: UInt64
}

/// Sums traffic across the physical `en*` interfaces via getifaddrs and
/// converts tick deltas to bytes/sec.
///
/// Virtual interfaces (utun VPN tunnels, bridges, awdl, llw) are skipped:
/// their traffic also crosses a physical interface, so including them counts
/// the same bytes twice. Counters are 32-bit, so deltas use wrapping
/// subtraction.
final class NetworkSampler {
    private struct Counters {
        var inBytes: UInt32 = 0
        var outBytes: UInt32 = 0
    }

    private var previous: [String: Counters] = [:]
    private var previousDate: Date?
    private var totalIn: UInt64 = 0
    private var totalOut: UInt64 = 0
    private var displayNames: [String: String] = [:]
    private var lastDisplayNameRefresh: Date?

    func sample() -> NetworkSnapshot? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return nil }
        defer { freeifaddrs(addrs) }

        var current: [String: Counters] = [:]
        var ipv4: [String: String] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = Int32(ifa.pointee.ifa_flags)
            let name = String(cString: ifa.pointee.ifa_name)
            guard name.hasPrefix("en"), flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let addr = ifa.pointee.ifa_addr else { continue }
            if addr.pointee.sa_family == UInt8(AF_LINK), let dataPointer = ifa.pointee.ifa_data {
                let data = dataPointer.assumingMemoryBound(to: if_data.self).pointee
                current[name] = Counters(inBytes: data.ifi_ibytes, outBytes: data.ifi_obytes)
            } else if addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    ipv4[name] = String(cString: host)
                }
            }
        }

        let now = Date()
        defer {
            previous = current
            previousDate = now
        }
        guard let previousDate, !previous.isEmpty else { return nil }
        let elapsed = now.timeIntervalSince(previousDate)
        guard elapsed > 0.1 else { return nil }

        var deltaInSum: UInt64 = 0
        var deltaOutSum: UInt64 = 0
        var busiest = ""
        var busiestDelta: UInt64 = 0
        for (name, counters) in current {
            guard let prev = previous[name] else { continue }
            let deltaIn = UInt64(counters.inBytes &- prev.inBytes)
            let deltaOut = UInt64(counters.outBytes &- prev.outBytes)
            deltaInSum += deltaIn
            deltaOutSum += deltaOut
            if deltaIn + deltaOut >= busiestDelta {
                busiestDelta = deltaIn + deltaOut
                busiest = name
            }
        }
        totalIn += deltaInSum
        totalOut += deltaOutSum

        // Under a full-tunnel VPN the default route is utunN; report the
        // physical interface actually carrying the bytes instead.
        let route = Self.defaultRouteInterface()
        let primary = route.flatMap { current[$0] != nil ? $0 : nil } ?? busiest
        return NetworkSnapshot(downBytesPerSec: Double(deltaInSum) / elapsed,
                               upBytesPerSec: Double(deltaOutSum) / elapsed,
                               primaryInterface: primary,
                               interfaceDisplayName: displayName(for: primary),
                               ipv4Address: ipv4[primary],
                               totalDownBytes: totalIn,
                               totalUpBytes: totalOut)
    }

    /// Interface of the IPv4 default route, from the dynamic store.
    private static func defaultRouteInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "MacStats" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString)
                as? [String: Any] else { return nil }
        return global["PrimaryInterface"] as? String
    }

    private func displayName(for bsdName: String) -> String? {
        guard !bsdName.isEmpty else { return nil }
        // Refresh at most every 5 minutes (also caches misses).
        if lastDisplayNameRefresh.map({ Date().timeIntervalSince($0) > 300 }) ?? true {
            lastDisplayNameRefresh = Date()
            var names: [String: String] = [:]
            if let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
                for interface in interfaces {
                    if let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                       let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? {
                        names[bsd] = display
                    }
                }
            }
            displayNames = names
        }
        return displayNames[bsdName]
    }
}
