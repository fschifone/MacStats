import Foundation

/// Byte and throughput formatting shared by the app and the widgets.
enum ByteFormat {
    /// Binary gigabytes with one decimal, the way Activity Monitor shows
    /// memory, e.g. "14.9 GB".
    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }

    /// Per-process memory: "512 MB", "1.25 GB".
    static func memory(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    /// Decimal storage size, the way Finder shows disks: "412 GB", "1.82 TB".
    static func diskSize(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1000 { return String(format: "%.2f TB", gb / 1000) }
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        return String(format: "%.1f GB", gb)
    }

    /// Kept for the fixed-width menu bar item: always whole decimal GB.
    static func diskGigabytes(_ bytes: UInt64) -> String {
        String(format: "%.0f GB", Double(bytes) / 1_000_000_000)
    }

    /// Adaptive decimal throughput, e.g. "890 KB/s" or "4.2 MB/s".
    static func rate(_ bytesPerSec: Double) -> String {
        let value = max(0, bytesPerSec)
        switch value {
        case ..<1000: return String(format: "%.0f B/s", value)
        case ..<999_500: return String(format: "%.0f KB/s", value / 1000)
        case ..<99_950_000: return String(format: "%.1f MB/s", value / 1_000_000)
        case ..<999_500_000: return String(format: "%.0f MB/s", value / 1_000_000)
        default: return String(format: "%.2f GB/s", value / 1_000_000_000)
        }
    }

    /// Short axis label for a throughput value: "0", "500K", "2.5M".
    static func shortRate(_ bytesPerSec: Double) -> String {
        let value = abs(bytesPerSec)
        switch value {
        case ..<1: return "0"
        case ..<1000: return String(format: "%.0f B", value)
        case ..<1_000_000: return String(format: "%.0f KB", value / 1000)
        case ..<10_000_000: return String(format: "%.1f MB", value / 1_000_000)
        case ..<1_000_000_000: return String(format: "%.0f MB", value / 1_000_000)
        default: return String(format: "%.1f GB", value / 1_000_000_000)
        }
    }

    /// Transferred total, e.g. "1.2 GB" (decimal).
    static func total(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .decimal)
    }
}

enum NumberFormat {
    /// 0...1 → "42%".
    static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, fraction) * 100).rounded()))%"
    }

    static func celsius(_ value: Double) -> String {
        "\(Int(value.rounded()))°C"
    }

    static func rpm(_ value: Double) -> String {
        "\(Int(value.rounded())) rpm"
    }

    static func watts(_ value: Double) -> String {
        abs(value) >= 10 ? String(format: "%.0f W", value) : String(format: "%.1f W", value)
    }
}

enum DurationFormat {
    /// "3h 12m", "2d 5h", "48m".
    static func compact(_ interval: TimeInterval) -> String {
        let minutes = Int(max(0, interval)) / 60
        let hours = minutes / 60
        let days = hours / 24
        if days > 0 { return "\(days)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m"
    }

    /// Like `compact`, but resolves seconds for short spans: "42s", "5m 08s".
    static func runtime(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return String(format: "%dm %02ds", seconds / 60, seconds % 60) }
        return compact(interval)
    }

    /// Minutes → "3:05 h" style used for battery estimates.
    static func hoursMinutes(_ minutes: Int) -> String {
        String(format: "%d:%02d h", minutes / 60, minutes % 60)
    }
}
