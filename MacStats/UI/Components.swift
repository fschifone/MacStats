import SwiftUI

/// Popover cards are dense; dashboard cards get taller charts with axes and
/// more detail. Sections read this from the environment.
enum CardLayout {
    case compact, expanded
}

private struct CardLayoutKey: EnvironmentKey {
    static let defaultValue = CardLayout.compact
}

private struct CardCollapsibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var cardLayout: CardLayout {
        get { self[CardLayoutKey.self] }
        set { self[CardLayoutKey.self] = newValue }
    }

    /// Only the popover lets cards fold; the dashboard always shows them open.
    var cardCollapsible: Bool {
        get { self[CardCollapsibleKey.self] }
        set { self[CardCollapsibleKey.self] = newValue }
    }
}

/// The building block of the popover and dashboard: icon, title, headline
/// value and optional detail, on a rounded inset surface.
struct MetricCard<Accessory: View, Content: View>: View {
    let metric: Metric
    var title: String?
    let value: String
    var valueColor: Color = .primary
    var subtitle: String?
    /// When non-nil the header toggles collapse.
    var collapseKey: String?
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    @Environment(\.cardLayout) private var layout
    @Environment(\.cardCollapsible) private var collapsible
    @ObservedObject private var settings = AppSettings.shared
    @State private var headerHovered = false

    private var canCollapse: Bool { layout == .compact && collapsible && collapseKey != nil }

    private var isCollapsed: Bool {
        guard canCollapse, let collapseKey else { return false }
        return settings.collapsedSections.contains(collapseKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout == .expanded ? 14 : 10) {
            header
            if !isCollapsed {
                content()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(layout == .expanded ? 16 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CardBackground())
        .clipShape(RoundedRectangle(cornerRadius: layout == .expanded ? 14 : 12, style: .continuous))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 9) {
            IconBadge(symbol: metric.symbol, tint: metric.tint, size: layout == .expanded ? 26 : 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(title ?? metric.title)
                    .font(.system(size: layout == .expanded ? 14 : 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if canCollapse, headerHovered || isCollapsed {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            }
            Spacer(minLength: 6)
            accessory()
            if !value.isEmpty {
            Text(value)
                .font(.system(size: layout == .expanded ? 24 : 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .contentShape(Rectangle())
        .onHover { headerHovered = $0 }
        .onTapGesture {
            guard canCollapse, let collapseKey else { return }
            withAnimation(.snappy(duration: 0.25)) {
                if settings.collapsedSections.contains(collapseKey) {
                    settings.collapsedSections.remove(collapseKey)
                } else {
                    settings.collapsedSections.insert(collapseKey)
                }
            }
        }
        .help(canCollapse ? (isCollapsed ? "Click to expand" : "Click to collapse") : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(canCollapse ? .isButton : [])
    }
}

extension MetricCard where Accessory == EmptyView {
    init(metric: Metric, title: String? = nil, value: String, valueColor: Color = .primary,
         subtitle: String? = nil, collapseKey: String? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(metric: metric, title: title, value: value, valueColor: valueColor,
                  subtitle: subtitle, collapseKey: collapseKey,
                  accessory: { EmptyView() }, content: content)
    }
}

struct CardBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cardLayout) private var layout

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout == .expanded ? 14 : 12, style: .continuous)
        ZStack {
            if layout == .expanded {
                shape.fill(Color(nsColor: .controlBackgroundColor))
            } else {
                shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045))
            }
            shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(layout == .expanded && colorScheme == .light ? 0.05 : 0), radius: 3, y: 1)
    }
}

/// One label/value pair in a stat grid.
struct StatItem: Identifiable {
    let label: String
    let value: String
    var color: Color?
    var help: String?
    var id: String { label }
}

/// Evenly spaced label-over-value grid, the standard way cards list detail.
struct StatGrid: View {
    let items: [StatItem]
    var columns = 3

    @Environment(\.cardLayout) private var layout

    var body: some View {
        let grid = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading),
                         count: max(1, columns))
        LazyVGrid(columns: grid, alignment: .leading, spacing: layout == .expanded ? 12 : 8) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.label)
                        .font(.system(size: layout == .expanded ? 11 : 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if let color = item.color {
                            Circle().fill(color).frame(width: 6, height: 6)
                        }
                        Text(item.value)
                            .font(.system(size: layout == .expanded ? 13 : 11.5, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(item.help ?? "")
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

/// Chart heights per layout.
extension CardLayout {
    var chartHeight: CGFloat { self == .expanded ? 180 : 52 }
    var showsAxes: Bool { self == .expanded }
    var statColumns: Int { self == .expanded ? 4 : 3 }
}

/// Small "unavailable" placeholder used inside cards.
struct EmptyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 6)
    }
}
