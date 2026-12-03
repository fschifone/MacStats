import SwiftUI

/// Activity-ring style gauge with rounded caps and a soft angular gradient.
struct RingGauge<Label: View>: View {
    let value: Double
    let tint: Color
    var lineWidth: CGFloat = 6
    @ViewBuilder var label: () -> Label

    var body: some View {
        let clamped = min(max(value, 0), 1)
        ZStack {
            Circle()
                .stroke(tint.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(clamped, 0.001))
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.65), tint],
                                    center: .center,
                                    startAngle: .degrees(0),
                                    endAngle: .degrees(max(360 * clamped, 1))),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            label()
        }
        .padding(lineWidth / 2)
        .animation(.smooth(duration: 0.5), value: clamped)
    }
}

extension RingGauge where Label == EmptyView {
    init(value: Double, tint: Color, lineWidth: CGFloat = 6) {
        self.init(value: value, tint: tint, lineWidth: lineWidth) { EmptyView() }
    }
}

/// Thin rounded progress bar.
struct CapsuleBar: View {
    let value: Double
    let tint: Color
    var height: CGFloat = 6
    /// Off for bars inside rows that reorder (process lists), where
    /// animating the width makes bars visibly lag behind their rows.
    var animated = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
                    .opacity(value > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
        .animation(animated ? .smooth(duration: 0.4) : nil, value: value)
        .accessibilityElement()
        .accessibilityValue(NumberFormat.percent(value))
    }
}

/// Stacked composition bar (memory, disk) with optional hover per segment.
struct SegmentedBar: View {
    struct Segment: Identifiable, Hashable {
        let id: String
        let label: String
        let fraction: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 8
    @Binding var hovered: String?

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(segments) { segment in
                    let dimmed = hovered != nil && hovered != segment.id
                    Rectangle()
                        .fill(segment.color.gradient)
                        .opacity(dimmed ? 0.3 : 1)
                        .frame(width: max(0, (geo.size.width - 1.5 * CGFloat(segments.count)) * segment.fraction))
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hovered = segment.id } else if hovered == segment.id { hovered = nil }
                        }
                        .help(segment.label)
                }
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .onHover { inside in if inside { hovered = nil } }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .animation(.smooth(duration: 0.25), value: hovered)
    }
}

/// System Settings–style colored icon tile.
struct IconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.monochrome)
            }
            .shadow(color: tint.opacity(0.25), radius: 1.5, y: 0.5)
            .accessibilityHidden(true)
    }
}
