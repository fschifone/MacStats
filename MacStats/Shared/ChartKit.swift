import Charts
import SwiftUI

struct HistoryPoint: Identifiable, Codable, Hashable, Sendable {
    let date: Date
    let value: Double
    var id: Date { date }
}

extension Array where Element == HistoryPoint {
    /// Bucket-averages the series down to at most `maxCount` points so long
    /// windows stay cheap to draw. Peaks survive as bucket maxima for
    /// spiky series when `keepPeaks` is set (network, disk).
    func downsampled(to maxCount: Int, keepPeaks: Bool = false) -> [HistoryPoint] {
        guard count > maxCount, maxCount > 1, let first, let last else { return self }
        let span = last.date.timeIntervalSince(first.date)
        guard span > 0 else { return self }
        let bucketSpan = span / Double(maxCount)
        var result: [HistoryPoint] = []
        result.reserveCapacity(maxCount + 1)
        var bucketStart = first.date
        var sum = 0.0, peak = -Double.infinity, n = 0
        var bucketDate = first.date
        for point in self {
            if point.date.timeIntervalSince(bucketStart) >= bucketSpan, n > 0 {
                result.append(HistoryPoint(date: bucketDate, value: keepPeaks ? peak : sum / Double(n)))
                bucketStart = point.date
                sum = 0; peak = -Double.infinity; n = 0
            }
            sum += point.value
            peak = Swift.max(peak, point.value)
            n += 1
            bucketDate = point.date
        }
        if n > 0 {
            result.append(HistoryPoint(date: bucketDate, value: keepPeaks ? peak : sum / Double(n)))
        }
        return result
    }

    /// Evenly spaced values over the last `window` seconds, for compact
    /// transport to the widgets.
    func resampled(points: Int, window: TimeInterval, now: Date = .now) -> [Double] {
        guard !isEmpty, points > 0 else { return [] }
        let start = now.addingTimeInterval(-window)
        let step = window / Double(points)
        var values: [Double] = []
        var index = 0
        for bucket in 0..<points {
            let bucketEnd = start.addingTimeInterval(step * Double(bucket + 1))
            var sum = 0.0, n = 0
            let isLast = bucket == points - 1
            while index < count, self[index].date < bucketEnd || (isLast && self[index].date <= now) {
                if self[index].date >= bucketEnd.addingTimeInterval(-step) {
                    sum += self[index].value
                    n += 1
                }
                index += 1
            }
            // Empty buckets (including leading ones before data existed) stay
            // NaN so the series keeps its true position on the time axis.
            values.append(n > 0 ? sum / Double(n) : .nan)
        }
        return values
    }
}

/// One line of a time-series chart.
struct ChartSeries: Identifiable {
    let id: String
    let label: String
    let color: Color
    let points: [HistoryPoint]
    /// Draw below the zero line (upload under download, write under read).
    var mirrored = false
}

/// How the Y axis is scaled.
enum ChartScale {
    /// Fixed domain, e.g. 0...1 for utilization.
    case fixed(ClosedRange<Double>)
    /// Auto-scaled from zero to a "nice" ceiling, never below `minimumTop`.
    case auto(minimumTop: Double)
    /// Fitted around the data with some padding (temperatures).
    case fitted(padding: Double, minimumSpan: Double)
}

/// The app-wide time-series chart: gradient area + smooth line on a fixed
/// sliding window, faint gridlines, optional axes and a hover inspector that
/// shows every series' value at the cursor.
struct TimeSeriesChart: View {
    let series: [ChartSeries]
    /// Visible window in seconds, ending at `now`.
    var window: TimeInterval
    var now: Date = .now
    var scale: ChartScale = .fixed(0...1)
    var format: (Double) -> String = NumberFormat.percent
    var axisFormat: ((Double) -> String)?
    var showsAxes = false
    var showsArea = true
    var interactive = true
    var maxPoints = 240

    @State private var hoverDate: Date?

    private var start: Date { now.addingTimeInterval(-window) }

    private var visible: [ChartSeries] {
        series.map { s in
            // Keep one point before the window so the line enters from the edge.
            var pts = s.points
            if let firstInside = pts.firstIndex(where: { $0.date >= start }) {
                pts = Array(pts[Swift.max(0, firstInside - 1)...])
            } else {
                pts = pts.suffix(1)
            }
            return ChartSeries(id: s.id, label: s.label, color: s.color,
                               points: pts.downsampled(to: maxPoints, keepPeaks: !isUtilization),
                               mirrored: s.mirrored)
        }
    }

    private var isUtilization: Bool {
        if case .fixed = scale { return true }
        return false
    }

    private var yDomain: ClosedRange<Double> {
        switch scale {
        case .fixed(let range):
            return range
        case .auto(let minimumTop):
            let top = niceCeiling(Swift.max(minimumTop, maxValue(mirrored: false) * 1.08))
            let hasMirror = series.contains(where: \.mirrored)
            let bottom = hasMirror ? -niceCeiling(Swift.max(minimumTop, maxValue(mirrored: true) * 1.08)) : 0
            return bottom...top
        case .fitted(let padding, let minimumSpan):
            let values = visible.flatMap { $0.points.map(\.value) }
            guard let lo = values.min(), let hi = values.max() else { return 0...100 }
            var low = (lo - padding).rounded(.down)
            var high = (hi + padding).rounded(.up)
            if high - low < minimumSpan {
                let mid = (high + low) / 2
                low = (mid - minimumSpan / 2).rounded(.down)
                high = (mid + minimumSpan / 2).rounded(.up)
            }
            return Swift.max(0, low)...high
        }
    }

    private func maxValue(mirrored: Bool) -> Double {
        visible.filter { $0.mirrored == mirrored }
            .flatMap { $0.points.filter { $0.date >= start }.map(\.value) }
            .max() ?? 0
    }

    var body: some View {
        let domain = yDomain
        let data = visible
        Chart {
            ForEach(data) { s in
                ForEach(s.points) { point in
                    let y = s.mirrored ? -point.value : point.value
                    if showsArea {
                        AreaMark(x: .value("Time", point.date),
                                 yStart: .value("Base", 0),
                                 yEnd: .value(s.label, y),
                                 series: .value("Series", s.id))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(colors: [s.color.opacity(0.32), s.color.opacity(0.02)],
                                               startPoint: s.mirrored ? .bottom : .top,
                                               endPoint: s.mirrored ? .top : .bottom))
                    }
                    LineMark(x: .value("Time", point.date),
                             y: .value(s.label, y),
                             series: .value("Series", s.id))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: showsAxes ? 1.8 : 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            if series.contains(where: \.mirrored) {
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(Color.primary.opacity(0.15))
                    .lineStyle(StrokeStyle(lineWidth: 0.5))
            }
            if let hoverDate {
                RuleMark(x: .value("Cursor", hoverDate))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                ForEach(hoverValues(at: hoverDate, in: data), id: \.series.id) { item in
                    PointMark(x: .value("Time", item.point.date),
                              y: .value(item.series.label, item.series.mirrored ? -item.point.value : item.point.value))
                        .foregroundStyle(item.series.color)
                        .symbolSize(28)
                }
            }
        }
        .chartXScale(domain: start...now)
        .chartYScale(domain: domain)
        .chartXAxis {
            if showsAxes {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel(format: .dateTime.hour().minute())
                        .font(.system(size: 9))
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: showsAxes ? 4 : 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: showsAxes ? [] : [2, 3]))
                    .foregroundStyle(Color.primary.opacity(showsAxes ? 0.08 : 0.07))
                if showsAxes, let v = value.as(Double.self) {
                    AxisValueLabel {
                        Text((axisFormat ?? format)(abs(v)))
                            .font(.system(size: 9))
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartPlotStyle { plot in
            plot.clipped()
        }
        .overlay(alignment: .topLeading) {
            // Compact charts have no axis labels; show the scale's top value
            // when it is data-driven so magnitudes stay readable.
            if !showsAxes, hoverDate == nil, !isUtilization {
                Text((axisFormat ?? format)(domain.upperBound))
                    .font(.system(size: 8.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 2)
                    .allowsHitTesting(false)
            }
        }
        .chartOverlay { proxy in
            if interactive {
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else { return }
                                let x = location.x - geo[plotFrame].origin.x
                                if let date: Date = proxy.value(atX: x),
                                   date >= (data.compactMap { $0.points.first?.date }.min() ?? now) {
                                    hoverDate = Swift.min(date, now)
                                } else {
                                    hoverDate = nil
                                }
                            case .ended:
                                hoverDate = nil
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            if let hoverDate, let plotFrame = proxy.plotFrame,
                               let xPos = proxy.position(forX: hoverDate) {
                                let frame = geo[plotFrame]
                                let cursorX = frame.origin.x + xPos
                                let onRight = xPos > frame.width / 2
                                HStack(spacing: 0) {
                                    if onRight { Spacer(minLength: 0) }
                                    tooltip(at: hoverDate, in: data).fixedSize()
                                    if !onRight { Spacer(minLength: 0) }
                                }
                                .padding(.leading, onRight ? 0 : cursorX + 8)
                                .padding(.trailing, onRight ? Swift.max(0, geo.size.width - cursorX + 8) : 0)
                                .frame(width: geo.size.width)
                                .allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilitySummary)
    }

    private struct HoverItem {
        let series: ChartSeries
        let point: HistoryPoint
    }

    private func hoverValues(at date: Date, in data: [ChartSeries]) -> [HoverItem] {
        data.compactMap { s in
            guard let nearest = s.points.min(by: {
                abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
            }) else { return nil }
            return HoverItem(series: s, point: nearest)
        }
    }

    private func tooltip(at date: Date, in data: [ChartSeries]) -> some View {
        let items = hoverValues(at: date, in: data)
        return VStack(alignment: .leading, spacing: 2) {
            Text(date, format: .dateTime.hour().minute().second())
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            ForEach(items, id: \.series.id) { item in
                HStack(spacing: 4) {
                    Circle().fill(item.series.color).frame(width: 6, height: 6)
                    if items.count > 1 {
                        Text(item.series.label)
                            .foregroundStyle(.secondary)
                    }
                    Text(format(item.point.value))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .font(.system(size: 10))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
    }

    private var accessibilitySummary: String {
        series.compactMap { s in
            s.points.last.map { "\(s.label) \(format($0.value))" }
        }.joined(separator: ", ")
    }

    /// Rounds up to 1, 2, 2.5 or 5 × 10ⁿ.
    private func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let exponent = floor(log10(value))
        let magnitude = pow(10, exponent)
        let fraction = value / magnitude
        let nice: Double
        switch fraction {
        case ...1: nice = 1
        case ...2: nice = 2
        case ...2.5: nice = 2.5
        case ...5: nice = 5
        default: nice = 10
        }
        return nice * magnitude
    }
}

/// Minimal sparkline for widgets and dense rows; draws evenly spaced values
/// (NaN = gap) without axes.
struct Sparkline: View {
    let values: [Double]
    let color: Color
    var maxValue: Double? = 1
    var minValue: Double = 0
    var fill = true
    var lineWidth: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let finite = values.filter(\.isFinite)
            guard values.count > 1, !finite.isEmpty else { return }
            let top = maxValue ?? Swift.max(finite.max() ?? 1, 0.000_001) * 1.1
            let step = size.width / CGFloat(values.count - 1)
            var line = Path()
            var area = Path()
            var started = false
            var lastX: CGFloat = 0
            var previousFinite = false
            for (index, value) in values.enumerated() {
                guard value.isFinite else {
                    // Close the current run so NaN renders as a gap.
                    if started && previousFinite {
                        area.addLine(to: CGPoint(x: lastX, y: size.height))
                        area.closeSubpath()
                    }
                    previousFinite = false
                    continue
                }
                let x = CGFloat(index) * step
                let span = Swift.max(top - minValue, 0.000_001)
                let normalized = Swift.min(Swift.max((value - minValue) / span, 0), 1)
                let y = size.height - CGFloat(normalized) * (size.height - lineWidth) - lineWidth / 2
                if !started || !previousFinite {
                    line.move(to: CGPoint(x: x, y: y))
                    area.move(to: CGPoint(x: x, y: size.height))
                    area.addLine(to: CGPoint(x: x, y: y))
                    started = true
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                    area.addLine(to: CGPoint(x: x, y: y))
                }
                lastX = x
                previousFinite = true
            }
            if previousFinite {
                area.addLine(to: CGPoint(x: lastX, y: size.height))
                area.closeSubpath()
            }
            if fill {
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.35), color.opacity(0.03)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            context.stroke(line, with: .color(color),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
