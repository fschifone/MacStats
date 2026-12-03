import AppIntents
import os
import SwiftUI
import WidgetKit

@main
struct MacStatsWidgetBundle: WidgetBundle {
    var body: some Widget {
        StatWidget()
        OverviewWidget()
    }
}

// MARK: - Configuration (extension only)

enum WidgetMetric: String, AppEnum, CaseIterable {
    case cpu, memory, gpu, network, disk, temperature, battery

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Stat"

    static let caseDisplayRepresentations: [WidgetMetric: DisplayRepresentation] = [
        .cpu: DisplayRepresentation(title: "CPU", image: .init(systemName: "cpu")),
        .memory: DisplayRepresentation(title: "Memory", image: .init(systemName: "memorychip")),
        .gpu: DisplayRepresentation(title: "GPU", image: .init(systemName: "cube.transparent")),
        .network: DisplayRepresentation(title: "Network", image: .init(systemName: "network")),
        .disk: DisplayRepresentation(title: "Disk", image: .init(systemName: "internaldrive")),
        .temperature: DisplayRepresentation(title: "Temperature", image: .init(systemName: "thermometer.medium")),
        .battery: DisplayRepresentation(title: "Battery", image: .init(systemName: "battery.75percent")),
    ]

    var kind: StatKind { StatKind(rawValue: rawValue) ?? .cpu }
}

struct SelectStatIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Stat"
    static let description = IntentDescription("Choose which stat the widget shows.")

    @Parameter(title: "Stat", default: .cpu)
    var stat: WidgetMetric

    init() {}

    init(stat: WidgetMetric) {
        self.stat = stat
    }
}

// MARK: - Timeline

/// Current entry plus a second one at the moment the data turns stale, so a
/// widget whose app quit says so instead of showing frozen numbers. The app
/// pushes reloads while running; 5 minutes is the fallback cadence.
private func makeTimeline(snapshot: WidgetSnapshot?, stat: StatKind) -> Timeline<StatsEntry> {
    let now = Date()
    var entries = [StatsEntry(date: now, snapshot: snapshot, stat: stat)]
    var next = now.addingTimeInterval(5 * 60)
    if let snapshot {
        let staleAt = snapshot.date.addingTimeInterval(601)
        if staleAt > now {
            entries.append(StatsEntry(date: staleAt, snapshot: snapshot, stat: stat))
            next = min(next, staleAt)
        }
    }
    return Timeline(entries: entries, policy: .after(next))
}

struct StatProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StatsEntry {
        StatsEntry(date: .now, snapshot: .sample, stat: .cpu)
    }

    func snapshot(for configuration: SelectStatIntent, in context: Context) async -> StatsEntry {
        let snapshot = context.isPreview ? (SharedStorage.readSnapshot() ?? .sample) : SharedStorage.readSnapshot()
        return StatsEntry(date: .now, snapshot: snapshot, stat: configuration.stat.kind)
    }

    func timeline(for configuration: SelectStatIntent, in context: Context) async -> Timeline<StatsEntry> {
        Logger(subsystem: "com.fabrizio.MacStats", category: "widgets")
            .debug("Stat timeline for \(configuration.stat.rawValue, privacy: .public)")
        return makeTimeline(snapshot: SharedStorage.readSnapshot(), stat: configuration.stat.kind)
    }
}

struct OverviewProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatsEntry {
        StatsEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatsEntry) -> Void) {
        let snapshot = context.isPreview ? (SharedStorage.readSnapshot() ?? .sample) : SharedStorage.readSnapshot()
        completion(StatsEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatsEntry>) -> Void) {
        completion(makeTimeline(snapshot: SharedStorage.readSnapshot(), stat: .cpu))
    }
}

// MARK: - Widgets

struct StatWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MacStatsStat", intent: SelectStatIntent.self, provider: StatProvider()) { entry in
            StatWidgetView(entry: entry)
                .widgetURL(URL(string: "macstats://dashboard/\(entry.stat.rawValue)"))
        }
        .configurationDisplayName("Stat")
        .description("One stat with a live gauge and its recent history.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MacStatsOverview", provider: OverviewProvider()) { entry in
            OverviewWidgetView(entry: entry)
                .widgetURL(URL(string: "macstats://dashboard"))
        }
        .configurationDisplayName("Overview")
        .description("CPU, memory, GPU, disk, network and battery at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

