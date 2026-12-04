import AppKit
import SwiftUI
import WidgetKit

/// Development aid: when launched with MACSTATS_SNAPSHOT_DIR set, renders
/// the popover, dashboard pages, settings panes and widgets (light and dark)
/// to PNG files using the app's own views — no screen-recording permission
/// needed. Does nothing in normal use.
@MainActor
enum DebugSnapshots {
    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["MACSTATS_SNAPSHOT_DIR"] else { return }
        let delay = Double(ProcessInfo.processInfo.environment["MACSTATS_SNAPSHOT_DELAY"] ?? "") ?? 12
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            await render(to: dir)
            if ProcessInfo.processInfo.environment["MACSTATS_SNAPSHOT_QUIT"] != nil {
                NSApp.terminate(nil)
            }
        }
    }

    private static func render(to dir: URL) async {
        let store = StatsStore.shared
        store.beginProcessSampling()
        DashboardView.isRenderingSnapshot = true
        SystemInfo.computerNameOverride = "MacBook Pro"
        defer { DashboardView.isRenderingSnapshot = false }
        try? await Task.sleep(for: .seconds(3))
        let entry = StatsEntry(date: .now, snapshot: store.makeWidgetSnapshot())

        for (scheme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            await capture(PopoverView(store: store), width: 360, height: nil,
                          name: "popover-\(scheme)", appearance: appearance, background: .windowBackgroundColor)

            for page in [DashboardPage.overview, .processes, .section(.cpu), .section(.memory), .section(.network), .section(.battery)] {
                DashboardNavigation.shared.selection = page
                let label: String
                switch page {
                case .overview: label = "overview"
                case .processes: label = "processes"
                case .section(let s): label = s.rawValue
                }
                await capture(DashboardView(store: store), width: 1100, height: 760,
                              name: "dashboard-\(label)-\(scheme)", appearance: appearance, background: .windowBackgroundColor)
            }
            DashboardNavigation.shared.selection = .overview

            for pane in SettingsPane.allCases {
                await capture(pane.view.frame(width: 520), width: 520, height: nil,
                              name: "settings-\(pane.rawValue)-\(scheme)", appearance: appearance,
                              background: .windowBackgroundColor)
            }

            await capture(WidgetShowcase(entry: entry), width: 1000, height: 560,
                          name: "widgets-showcase-\(scheme)", appearance: appearance, background: .black)

            let widgetSizes: [(WidgetFamily, CGFloat, CGFloat, String)] = [
                (.systemSmall, 170, 170, "small"), (.systemMedium, 364, 170, "medium"), (.systemLarge, 364, 382, "large"),
            ]
            for (family, w, h, label) in widgetSizes {
                await capture(widgetFrame(OverviewWidgetView(entry: entry, familyOverride: family), w, h),
                              width: w + 40, height: h + 40, name: "widget-overview-\(label)-\(scheme)",
                              appearance: appearance, background: .underPageBackgroundColor)
            }
            for stat in StatKind.allCases {
                var statEntry = entry
                statEntry.stat = stat
                await capture(widgetFrame(StatWidgetView(entry: statEntry, familyOverride: .systemSmall), 170, 170),
                              width: 210, height: 210, name: "widget-stat-\(stat.rawValue)-small-\(scheme)",
                              appearance: appearance, background: .underPageBackgroundColor)
            }
            for stat in [StatKind.cpu, .network, .battery] {
                var statEntry = entry
                statEntry.stat = stat
                await capture(widgetFrame(StatWidgetView(entry: statEntry, familyOverride: .systemMedium), 364, 170),
                              width: 404, height: 210, name: "widget-stat-\(stat.rawValue)-medium-\(scheme)",
                              appearance: appearance, background: .underPageBackgroundColor)
            }
        }
        store.endProcessSampling()
        print("MacStats snapshots written to \(dir.path)")
    }

    /// Approximates the system widget chrome: rounded tile with padding.
    private static func widgetFrame<V: View>(_ view: V, _ w: CGFloat, _ h: CGFloat) -> some View {
        view
            .padding(16)
            .frame(width: w, height: h)
            .background(LinearGradient(colors: [Color(nsColor: .windowBackgroundColor),
                                                Color(nsColor: .underPageBackgroundColor)],
                                       startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .frame(width: w + 40, height: h + 40)
    }

    private static func capture<V: View>(_ view: V, width: CGFloat, height: CGFloat?, name: String,
                                         appearance: NSAppearance.Name, background: NSColor) async {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: height ?? 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = background
        window.contentView = hosting
        window.orderFrontRegardless()
        if height == nil {
            hosting.frame.size.width = width
            hosting.layoutSubtreeIfNeeded()
            let fitting = hosting.fittingSize
            window.setContentSize(NSSize(width: width, height: max(fitting.height, 40)))
        }
        try? await Task.sleep(for: .milliseconds(900))
        hosting.layoutSubtreeIfNeeded()
        let bounds = hosting.bounds
        // Render at 2× so the images stay sharp on Retina displays and in docs.
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(bounds.width * scale),
                                         pixelsHigh: Int(bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { window.close(); return }
        rep.size = bounds.size
        // Paint the window background first so transparent areas look right.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        window.appearance?.performAsCurrentDrawingAppearance {
            background.setFill()
            bounds.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        hosting.cacheDisplay(in: bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: "\(name).png", relativeTo: dirURL(for: name)))
        }
        window.orderOut(nil)
        window.close()
    }

    private static func dirURL(for _: String) -> URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACSTATS_SNAPSHOT_DIR"] ?? NSTemporaryDirectory(),
            isDirectory: true)
    }
}

/// A desktop-like arrangement of every widget for documentation.
private struct WidgetShowcase: View {
    let entry: StatsEntry

    private func with(_ stat: StatKind) -> StatsEntry {
        var e = entry
        e.stat = stat
        return e
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.32, blue: 0.62),
                                    Color(red: 0.42, green: 0.27, blue: 0.62),
                                    Color(red: 0.86, green: 0.45, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(alignment: .top, spacing: 20) {
                tile(OverviewWidgetView(entry: entry, familyOverride: .systemLarge), 344, 362)
                VStack(spacing: 20) {
                    tile(OverviewWidgetView(entry: entry, familyOverride: .systemMedium), 344, 171)
                    tile(StatWidgetView(entry: with(.network), familyOverride: .systemMedium), 344, 171)
                }
                VStack(spacing: 20) {
                    tile(StatWidgetView(entry: with(.temperature), familyOverride: .systemSmall), 171, 171)
                    tile(StatWidgetView(entry: with(.cpu), familyOverride: .systemSmall), 171, 171)
                }
            }
            .padding(40)
        }
        .frame(width: 1000, height: 560)
    }

    private func tile<V: View>(_ view: V, _ w: CGFloat, _ h: CGFloat) -> some View {
        view
            .padding(14)
            .frame(width: w, height: h)
            .background(.regularMaterial)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
