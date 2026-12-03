import AppKit
import Darwin
import Foundation
import SystemConfiguration

struct ProcessUsage: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    /// Percent of one core, Activity Monitor style (can exceed 100).
    let cpuPercent: Double
    /// Physical footprint ("Memory" column in Activity Monitor).
    let memory: UInt64
    let bundlePath: String?

    var id: pid_t { pid }
}

/// Per-process CPU and memory from `proc_pid_rusage`. Only the user's own
/// processes are readable without root, which covers the apps people care
/// about. CPU% is computed from deltas, so the first sample reports 0.
@MainActor
final class ProcessSampler {
    private var previousCPU: [pid_t: UInt64] = [:]
    private var previousDate: Date?
    private var nameCache: [pid_t: (name: String, bundle: String?)] = [:]
    private let ticksToNanos: Double

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksToNanos = timebase.denom > 0 ? Double(timebase.numer) / Double(timebase.denom) : 1
    }

    func sample() -> [ProcessUsage] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }

        let now = Date()
        let elapsedNanos = previousDate.map { now.timeIntervalSince($0) * 1e9 } ?? 0
        var currentCPU: [pid_t: UInt64] = [:]
        var result: [ProcessUsage] = []
        result.reserveCapacity(Int(filled))

        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard status == 0 else { continue }
            let cpuTicks = info.ri_user_time + info.ri_system_time
            currentCPU[pid] = cpuTicks

            var cpuPercent = 0.0
            if elapsedNanos > 0, let previous = previousCPU[pid], cpuTicks >= previous {
                cpuPercent = Double(cpuTicks - previous) * ticksToNanos / elapsedNanos * 100
            }
            let identity = identity(for: pid)
            result.append(ProcessUsage(pid: pid,
                                       name: identity.name,
                                       cpuPercent: cpuPercent,
                                       memory: info.ri_phys_footprint,
                                       bundlePath: identity.bundle))
        }

        previousCPU = currentCPU
        previousDate = now
        nameCache = nameCache.filter { currentCPU[$0.key] != nil }
        return result
    }

    private func identity(for pid: pid_t) -> (name: String, bundle: String?) {
        if let cached = nameCache[pid] { return cached }
        var name = ""
        var bundle: String?
        if let app = NSRunningApplication(processIdentifier: pid), let localized = app.localizedName {
            name = localized
            bundle = app.bundleURL?.path
        }
        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
            let path = String(cString: pathBuffer)
            if name.isEmpty { name = (path as NSString).lastPathComponent }
            if bundle == nil, let range = path.range(of: ".app/") {
                bundle = String(path[..<range.lowerBound]) + ".app"
            }
        }
        if name.isEmpty {
            var nameBuffer = [CChar](repeating: 0, count: 64)
            proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            name = String(cString: nameBuffer)
        }
        if name.isEmpty { name = "pid \(pid)" }
        let identity = (name, bundle)
        nameCache[pid] = identity
        return identity
    }
}

/// Static facts about this Mac.
enum SystemInfo {
    /// "Apple M3 Pro".
    static let chipName: String = {
        sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
    }()

    /// "Mac15,7".
    static let modelIdentifier: String = sysctlString("hw.model") ?? "Mac"

    static let physicalMemory: UInt64 = {
        var size = MemoryLayout<UInt64>.size
        var value: UInt64 = 0
        sysctlbyname("hw.memsize", &value, &size, nil, 0)
        return value
    }()

    static let osVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }()

    /// Lets documentation screenshots avoid showing the real computer name.
    @MainActor static var computerNameOverride: String?

    @MainActor static var computerName: String {
        computerNameOverride ?? (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
