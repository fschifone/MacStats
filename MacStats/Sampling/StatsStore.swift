import Foundation
import WidgetKit

@MainActor
final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    /// How much history is kept in memory, independent of the displayed
    /// window, so changing the window in Settings applies instantly.
    static let retention: TimeInterval = 60 * 60

    // All state changes are announced once per tick (objectWillChange) rather
    // than per property, which keeps SwiftUI redraws to one pass per sample.
    private(set) var lastUpdate = Date()
    private(set) var latestCPU: CPUSnapshot?
    private(set) var cpuHistory: [HistoryPoint] = []
    private(set) var cpuUserHistory: [HistoryPoint] = []
    private(set) var cpuSystemHistory: [HistoryPoint] = []
    private(set) var latestMemory: MemorySnapshot?
    private(set) var memoryHistory: [HistoryPoint] = []
    private(set) var latestNetwork: NetworkSnapshot?
    private(set) var networkDownHistory: [HistoryPoint] = []
    private(set) var networkUpHistory: [HistoryPoint] = []
    private(set) var latestDisk: DiskSnapshot?
    private(set) var diskReadHistory: [HistoryPoint] = []
    private(set) var diskWriteHistory: [HistoryPoint] = []
    private(set) var latestSensors: SensorsSnapshot?
    private(set) var cpuTempHistory: [HistoryPoint] = []
    private(set) var gpuTempHistory: [HistoryPoint] = []
    private(set) var fanHistory: [HistoryPoint] = []
    private(set) var latestGPU: GPUSnapshot?
    private(set) var gpuHistory: [HistoryPoint] = []
    private(set) var latestBattery: BatterySnapshot?
    private(set) var batteryHistory: [HistoryPoint] = []
    private(set) var bluetoothDevices: [BluetoothDeviceInfo] = []
    private(set) var uptime: UptimeSnapshot = UptimeSampler.sample()
    private(set) var processes: [ProcessUsage] = []
    /// When the Mac last switched to battery power (nil while on AC or when
    /// unknown), so runtime estimates ignore time spent plugged in.
    private(set) var onBatterySince: Date?

    let cpuSampler = CPUSampler()
    let memorySampler = MemorySampler()
    let networkSampler = NetworkSampler()
    let diskSampler = DiskSampler()
    let sensorsSampler = SensorsSampler()
    let gpuSampler = GPUSampler()
    let batterySampler = BatterySampler()
    let bluetoothSampler = BluetoothSampler()
    let processSampler = ProcessSampler()
    /// Reading every die sensor is ~50 ms of IPC, so it runs off the main
    /// thread; each tick shows the reading the previous tick started.
    private lazy var sensorsReader = OffMainSampler { [sensorsSampler] in sensorsSampler.sample() }
    private var timer: Timer?
    private var lastWidgetWrite: Date?
    private var lastWidgetReload: Date?

    /// Views showing the process list register interest so the (relatively
    /// costly) per-process scan only runs while someone is looking.
    private var processDemand = 0

    /// Set while the full process list is on screen: also lists processes
    /// owned by other users, which is costlier than the user's own.
    var wantsAllProcesses = false

    /// Fired after each sampling tick so AppKit (status items) can refresh.
    var onUpdate: (() -> Void)?

    init() {
        batteryHistory = Self.loadBatteryHistory()
    }

    func start() {
        guard timer == nil else { return }
        tick()
        scheduleTimer()
    }

    /// Call after AppSettings.refreshInterval changes.
    func restartTimer() {
        timer?.invalidate()
        timer = nil
        scheduleTimer()
    }

    func beginProcessSampling() {
        processDemand += 1
        if processDemand == 1 {
            _ = processSampler.sample() // prime the CPU deltas
        }
    }

    func endProcessSampling() {
        processDemand = max(0, processDemand - 1)
        if processDemand == 0 { processes = [] }
    }

    private func scheduleTimer() {
        let timer = Timer(timeInterval: AppSettings.shared.refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = AppSettings.shared.refreshInterval * 0.1
        // .common keeps sampling alive while menus/popovers are open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        objectWillChange.send()
        let now = Date()
        lastUpdate = now

        if let snapshot = cpuSampler.sample() {
            latestCPU = snapshot
            append(&cpuHistory, snapshot.totalUsage, now)
            append(&cpuUserHistory, snapshot.userUsage, now)
            append(&cpuSystemHistory, snapshot.systemUsage, now)
        }
        if let snapshot = memorySampler.sample() {
            latestMemory = snapshot
            append(&memoryHistory, snapshot.usedFraction, now)
        }
        if let snapshot = networkSampler.sample() {
            latestNetwork = snapshot
            append(&networkDownHistory, snapshot.downBytesPerSec, now)
            append(&networkUpHistory, snapshot.upBytesPerSec, now)
        }
        if let snapshot = diskSampler.sample() {
            // The first sample has no delta yet; don't plot a fake zero.
            if latestDisk != nil {
                append(&diskReadHistory, snapshot.readBytesPerSec, now)
                append(&diskWriteHistory, snapshot.writeBytesPerSec, now)
            }
            latestDisk = snapshot
        }
        if let snapshot = sensorsReader.next() {
            latestSensors = snapshot
            if let temp = snapshot.cpuTemperature { append(&cpuTempHistory, temp, now) }
            if let temp = snapshot.gpuTemperature { append(&gpuTempHistory, temp, now) }
            if let rpm = snapshot.fanRPM.max() { append(&fanHistory, rpm, now) }
        }
        if let snapshot = gpuSampler.sample() {
            latestGPU = snapshot
            append(&gpuHistory, snapshot.utilization, now)
        }
        let wasOnBattery = latestBattery.map { !$0.onACPower } ?? false
        latestBattery = batterySampler.sample()
        if let battery = latestBattery {
            if battery.onACPower {
                onBatterySince = nil
            } else if !wasOnBattery {
                onBatterySince = now
            }
            appendBatteryPoint(level: battery.level, now: now)
        }
        bluetoothDevices = bluetoothSampler.sample()
        uptime = UptimeSampler.sample()
        if processDemand > 0 {
            processes = processSampler.sample(includeSystem: wantsAllProcesses)
        }
        onUpdate?()
        exportWidgetSnapshotIfNeeded(now: now)
    }

    // MARK: - History

    private func append(_ history: inout [HistoryPoint], _ value: Double, _ now: Date) {
        history.append(HistoryPoint(date: now, value: value))
        let cutoff = now.addingTimeInterval(-Self.retention)
        if let first = history.first, first.date < cutoff {
            let drop = history.firstIndex { $0.date >= cutoff } ?? history.count
            history.removeFirst(drop)
        }
    }

    /// Battery drains slowly, so its history is downsampled to one point
    /// every 30 s, retained for 24 h and persisted across launches.
    private static let batteryHistoryInterval: TimeInterval = 30
    private static let batteryHistoryRetention: TimeInterval = 24 * 3600

    private func appendBatteryPoint(level: Double, now: Date) {
        if let last = batteryHistory.last, now.timeIntervalSince(last.date) < Self.batteryHistoryInterval {
            return
        }
        batteryHistory.append(HistoryPoint(date: now, value: level))
        let cutoff = now.addingTimeInterval(-Self.batteryHistoryRetention)
        batteryHistory.removeAll { $0.date < cutoff }
        saveBatteryHistory()
    }

    private static func loadBatteryHistory() -> [HistoryPoint] {
        guard let data = try? Data(contentsOf: SharedStorage.batteryHistoryURL),
              let points = try? JSONDecoder().decode([HistoryPoint].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-batteryHistoryRetention)
        return points.filter { $0.date >= cutoff && $0.date <= Date() }.sorted { $0.date < $1.date }
    }

    private func saveBatteryHistory() {
        let points = batteryHistory
        Task.detached(priority: .background) {
            guard let data = try? JSONEncoder().encode(points) else { return }
            try? FileManager.default.createDirectory(at: SharedStorage.directory, withIntermediateDirectories: true)
            try? data.write(to: SharedStorage.batteryHistoryURL, options: .atomic)
        }
    }

    // MARK: - Widgets

    /// Writes the widget snapshot every 5 s and asks WidgetKit to reload at
    /// most once a minute (WidgetKit applies its own budget on top).
    private func exportWidgetSnapshotIfNeeded(now: Date) {
        if let last = lastWidgetWrite, now.timeIntervalSince(last) < 5 { return }
        lastWidgetWrite = now
        let snapshot = makeWidgetSnapshot(now: now)
        let reload = lastWidgetReload.map { now.timeIntervalSince($0) >= 60 } ?? true
        if reload { lastWidgetReload = now }
        Task.detached(priority: .utility) {
            SharedStorage.write(snapshot)
            // Reload only after the file is on disk, so widgets read it.
            if reload { WidgetCenter.shared.reloadAllTimelines() }
        }
    }

    func makeWidgetSnapshot(now: Date = .now) -> WidgetSnapshot {
        let n = WidgetSnapshot.historyPoints
        let w = WidgetSnapshot.historyWindow
        var s = WidgetSnapshot(date: now, chipName: SystemInfo.chipName)
        s.cpuUsage = latestCPU?.totalUsage
        s.cpuUser = latestCPU?.userUsage
        s.cpuSystem = latestCPU?.systemUsage
        s.coreCount = latestCPU?.perCoreUsage.count ?? 0
        s.cpuHistory = cpuHistory.resampled(points: n, window: w, now: now)
        s.memoryUsed = latestMemory?.used
        s.memoryTotal = latestMemory?.total
        s.memoryPressure = latestMemory?.pressureLevel ?? 1
        s.memoryHistory = memoryHistory.resampled(points: n, window: w, now: now)
        s.gpuUsage = latestGPU?.utilization
        s.gpuHistory = gpuHistory.resampled(points: n, window: w, now: now)
        s.networkDown = latestNetwork?.downBytesPerSec
        s.networkUp = latestNetwork?.upBytesPerSec
        s.networkDownHistory = networkDownHistory.resampled(points: n, window: w, now: now)
        s.networkUpHistory = networkUpHistory.resampled(points: n, window: w, now: now)
        s.networkInterface = latestNetwork?.interfaceDisplayName ?? latestNetwork?.primaryInterface
        s.diskFree = latestDisk?.freeBytes
        s.diskTotal = latestDisk?.totalBytes
        s.diskName = latestDisk?.volumeName
        s.cpuTemperature = latestSensors?.cpuTemperature
        s.gpuTemperature = latestSensors?.gpuTemperature
        s.temperatureHistory = cpuTempHistory.resampled(points: n, window: w, now: now)
        s.fanRPM = latestSensors?.fanRPM.max()
        s.fanMaxRPM = latestSensors?.fanMaxRPM.max()
        if let battery = latestBattery {
            s.batteryLevel = battery.level
            s.batteryCharging = battery.isCharging
            s.batteryOnAC = battery.onACPower
            s.batteryMinutes = battery.minutesRemaining
            s.batteryHistory = batteryHistory.resampled(points: n, window: 12 * 3600, now: now)
        }
        s.uptime = uptime.awake
        return s
    }
}

/// Runs a slow sampler on a background queue so a tick never blocks the UI
/// on it. `next()` hands back the newest finished sample (once) and starts
/// the following one, so values trail by one refresh interval. The very
/// first call samples synchronously so there is something to show at launch.
/// The sampler is only ever entered by one thread at a time.
@MainActor
final class OffMainSampler<Value> {
    private let work: () -> Value?
    private let queue = DispatchQueue(label: "com.fabrizio.MacStats.sampler", qos: .userInitiated)
    private var finished: Value?
    private var isRunning = false
    private var isPrimed = false

    init(_ work: @escaping () -> Value?) {
        self.work = work
    }

    func next() -> Value? {
        guard isPrimed else {
            isPrimed = true
            return work()
        }
        let result = finished
        finished = nil
        if !isRunning {
            isRunning = true
            let work = work
            queue.async {
                let value = work()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.finished = value
                        self.isRunning = false
                    }
                }
            }
        }
        return result
    }
}
