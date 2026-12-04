import AppKit
import Darwin
import Foundation
import SystemConfiguration

struct ProcessUsage: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    /// Percent of one core, Activity Monitor style (can exceed 100).
    let cpuPercent: Double
    /// Physical footprint ("Memory" column in Activity Monitor); resident
    /// size for processes owned by other users.
    let memory: UInt64
    let bundlePath: String?
    var startTime: Date?
    var uid: uid_t = getuid()

    var id: pid_t { pid }

    /// Only the user's own processes can be signalled without root.
    var isOwn: Bool { uid == getuid() }

    var user: String { UserNames.name(for: uid) }

    /// Sort key for the "Running" column: oldest first, unknown last.
    var startSortKey: TimeInterval { startTime?.timeIntervalSinceReferenceDate ?? .greatestFiniteMagnitude }

    func runningTime(at now: Date = Date()) -> TimeInterval? {
        startTime.map { max(0, now.timeIntervalSince($0)) }
    }
}

enum UserNames {
    private static var cache: [uid_t: String] = [:]
    private static let lock = NSLock()

    static func name(for uid: uid_t) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[uid] { return cached }
        let name = getpwuid(uid).flatMap { String(validatingUTF8: $0.pointee.pw_name) } ?? "\(uid)"
        cache[uid] = name
        return name
    }
}

/// Per-process CPU and memory from `proc_pid_rusage`. Only the user's own
/// processes are readable that way without root; `SystemProcessScanner`
/// fills in everyone else's when the full list is requested. CPU% is
/// computed from deltas, so the first sample reports 0.
@MainActor
final class ProcessSampler {
    private struct Identity {
        let name: String
        let bundle: String?
        let startTime: Date?
        let uid: uid_t
    }

    private var previousCPU: [pid_t: UInt64] = [:]
    private var previousDate: Date?
    private var identityCache: [pid_t: Identity] = [:]
    private let ticksToNanos: Double
    private let systemScanner = SystemProcessScanner()

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksToNanos = timebase.denom > 0 ? Double(timebase.numer) / Double(timebase.denom) : 1
    }

    /// - Parameter includeSystem: also list processes owned by other users
    ///   (root daemons, WindowServer…), which costs a `ps` run per sample.
    func sample(includeSystem: Bool = false) -> [ProcessUsage] {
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
                                       bundlePath: identity.bundle,
                                       startTime: identity.startTime,
                                       uid: identity.uid))
        }

        previousCPU = currentCPU
        previousDate = now
        identityCache = identityCache.filter { currentCPU[$0.key] != nil }

        if includeSystem {
            systemScanner.refresh()
            result.append(contentsOf: systemScanner.latest.filter { currentCPU[$0.pid] == nil })
        } else {
            systemScanner.reset()
        }
        return result
    }

    private func identity(for pid: pid_t) -> Identity {
        if let cached = identityCache[pid] { return cached }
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
            if bundle == nil { bundle = Self.bundlePath(forExecutable: path) }
        }
        if name.isEmpty {
            var nameBuffer = [CChar](repeating: 0, count: 64)
            proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            name = String(cString: nameBuffer)
        }
        if name.isEmpty { name = "pid \(pid)" }
        let bsd = Self.bsdInfo(of: pid)
        let identity = Identity(name: name, bundle: bundle, startTime: bsd?.start, uid: bsd?.uid ?? getuid())
        identityCache[pid] = identity
        return identity
    }

    nonisolated static func bundlePath(forExecutable path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// Launch time and owner straight from the kernel; nil once the process
    /// is gone (or isn't ours to inspect).
    nonisolated static func bsdInfo(of pid: pid_t) -> (start: Date, uid: uid_t)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let start = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
        return (start, info.pbi_uid)
    }
}

/// Lists processes owned by other users. Their accounting isn't readable
/// through libproc without root, but `/bin/ps` is setuid and can report it.
/// Runs off the main thread; results lag one sample behind.
@MainActor
final class SystemProcessScanner {
    private struct Row: Sendable {
        let pid: pid_t
        let uid: uid_t
        let memory: UInt64
        let elapsed: TimeInterval
        let cpuSeconds: Double
        let path: String
    }

    private(set) var latest: [ProcessUsage] = []
    private var isRunning = false
    private var generation = 0
    private var previousCPU: [pid_t: Double] = [:]
    private var previousDate: Date?
    private var startTimes: [pid_t: Date] = [:]
    private let queue = DispatchQueue(label: "com.fabrizio.MacStats.ps", qos: .utility)

    func refresh() {
        guard !isRunning else { return }
        isRunning = true
        let generation = generation
        queue.async {
            let rows = Self.runPS()
            Task { @MainActor in
                self.isRunning = false
                if generation == self.generation { self.ingest(rows) }
            }
        }
    }

    func reset() {
        guard !latest.isEmpty || previousDate != nil else { return }
        generation += 1
        latest = []
        previousCPU = [:]
        previousDate = nil
        startTimes = [:]
    }

    private func ingest(_ rows: [Row]) {
        let now = Date()
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0
        let me = getuid()
        var currentCPU: [pid_t: Double] = [:]
        var starts: [pid_t: Date] = [:]
        var result: [ProcessUsage] = []
        for row in rows where row.uid != me {
            currentCPU[row.pid] = row.cpuSeconds
            var cpuPercent = 0.0
            if elapsed > 0, let previous = previousCPU[row.pid], row.cpuSeconds >= previous {
                cpuPercent = (row.cpuSeconds - previous) / elapsed * 100
            }
            // `etime` has one-second resolution; keep the first estimate so
            // the launch time doesn't jitter between samples.
            let start = startTimes[row.pid] ?? now.addingTimeInterval(-row.elapsed)
            starts[row.pid] = start
            let name = (row.path as NSString).lastPathComponent
            result.append(ProcessUsage(pid: row.pid,
                                       name: name.isEmpty ? "pid \(row.pid)" : name,
                                       cpuPercent: cpuPercent,
                                       memory: row.memory,
                                       bundlePath: ProcessSampler.bundlePath(forExecutable: row.path),
                                       startTime: start,
                                       uid: row.uid))
        }
        previousCPU = currentCPU
        previousDate = now
        startTimes = starts
        latest = result
    }

    private nonisolated static func runPS() -> [Row] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,uid=,rss=,etime=,time=,comm="]
        // Fixed locale so decimals in `time` always use a dot.
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var rows: [Row] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard fields.count == 6, let pid = pid_t(fields[0]), let uid = uid_t(fields[1]) else { continue }
            rows.append(Row(pid: pid, uid: uid,
                            memory: (UInt64(fields[2]) ?? 0) * 1024,
                            elapsed: parseClock(fields[3]),
                            cpuSeconds: parseClock(fields[4]),
                            path: String(fields[5])))
        }
        return rows
    }

    /// Parses ps clock values: `[[dd-]hh:]mm:ss[.cc]`.
    nonisolated static func parseClock(_ text: Substring) -> Double {
        var days = 0.0
        var rest = text
        if let dash = text.firstIndex(of: "-") {
            days = Double(text[..<dash]) ?? 0
            rest = text[text.index(after: dash)...]
        }
        let seconds = rest.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        return days * 86_400 + seconds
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
