import AppKit
import Charts
import SwiftUI
import VitalsCore

/// Memory, CPU and swap over time, one chart each because their scales differ, above a strip of
/// the status colours. They share the time axis and the pointer.
struct HistoryCharts: View {
    let data: HistoryData
    @Binding var pointedDate: Date?

    var body: some View {
        let pointed = pointedDate.flatMap(data.point(at:))
        VStack(alignment: .leading, spacing: 14) {
            HistoryChart(
                title: "Memory used", data: data, value: \.memoryPercent, maximum: 100, marks: [0, 50, 100],
                format: Format.percent, pointed: pointed, pointedDate: $pointedDate)
            HistoryChart(
                title: "CPU in use", data: data, value: \.cpuPercent, maximum: 100, marks: [0, 50, 100],
                format: Format.percent, pointed: pointed, peak: pointed?.cpuPeakPercent, pointedDate: $pointedDate)
            HistoryChart(
                title: "Swap used", data: data, value: \.swapGigabytes, maximum: Double(swapMaximum),
                marks: [0, Double(swapMaximum) / 2, Double(swapMaximum)],
                format: Self.gigabytes, pointed: pointed, pointedDate: $pointedDate)
            LevelStrip(data: data, pointed: pointed)
        }
    }

    /// Like `Format.memory`, with "0 kB" rather than "Zero kB" on the axis.
    private static func gigabytes(_ value: Double) -> String {
        Int64(value * Double(1 << 30)).formatted(.byteCount(style: .memory, spellsOutZero: false))
    }

    /// The next even number of gigabytes over the highest swap, so the axis has a whole middle.
    private var swapMaximum: Int {
        let highest = data.points.compactMap(\.swapGigabytes).max() ?? 0
        return max(2, Int((highest / 2).rounded(.up)) * 2)
    }
}

/// Names of plotted values nobody sees or hears, so they are not translated.
private enum Plot {
    static let run = "Run"
    static let bottom = "Bottom"
    static let top = "Top"
}

extension HistoryPoint {
    var swapGigabytes: Double? { swapBytes.map { Double($0) / Double(1 << 30) } }
}

/// One measure as a line over a light fill, broken where nothing was measured.
private struct HistoryChart: View {
    let title: LocalizedStringKey
    let data: HistoryData
    let value: KeyPath<HistoryPoint, Double?>
    let maximum: Double
    let marks: [Double]
    let format: (Double) -> String
    let pointed: HistoryPoint?
    var peak: Double?
    @Binding var pointedDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .foregroundStyle(.secondary)
                if let shown = (pointed ?? data.points.last)?[keyPath: value] {
                    Text(verbatim: format(shown))
                        .fontWeight(.semibold)
                }
                if let peak {
                    Text("peak \(format(peak))", comment: "Beside the average CPU use at the pointed time: the highest.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .monospacedDigit()
            Chart {
                ForEach(Array(data.segments.enumerated()), id: \.offset) { index, segment in
                    ForEach(segment) { point in
                        if let y = point[keyPath: value] {
                            AreaMark(x: .value("Time", point.date), y: .value(title, y), series: .value(Plot.run, index))
                                .foregroundStyle(Color.chart.opacity(0.12))
                            LineMark(x: .value("Time", point.date), y: .value(title, y), series: .value(Plot.run, index))
                                .foregroundStyle(Color.chart)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                    // A line needs two points.
                    if segment.count == 1, let y = segment[0][keyPath: value] {
                        PointMark(x: .value("Time", segment[0].date), y: .value(title, y))
                            .foregroundStyle(Color.chart)
                            .symbolSize(16)
                    }
                }
                if let pointed, let y = pointed[keyPath: value] {
                    RuleMark(x: .value("Time", pointed.date))
                        .foregroundStyle(Color.gray)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", pointed.date), y: .value(title, y))
                        .foregroundStyle(Color.chart)
                        .symbolSize(60)
                }
            }
            .chartXScale(domain: data.domain)
            .chartYScale(domain: 0...maximum)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                    AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 1))
                    AxisValueLabel()
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: marks) { mark in
                    AxisGridLine()
                    AxisValueLabel {
                        if let y = mark.as(Double.self) {
                            Text(verbatim: format(y))
                                .frame(width: LevelStrip.axisWidth, alignment: .leading)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Color.clear
                        .contentShape(.rect)
                        .onContinuousHover { phase in
                            guard case .active(let location) = phase, let plot = proxy.plotFrame else {
                                pointedDate = nil
                                return
                            }
                            pointedDate = proxy.value(atX: location.x - geometry[plot].minX, as: Date.self)
                        }
                }
            }
            .frame(height: 96)
            .accessibilityLabel(Text(title))
        }
    }
}

/// The level over time: yellow and red stretches, grey while all was good. The Problems list
/// names each stretch, so the colour is never the only sign.
private struct LevelStrip: View {
    /// The room every chart leaves for its axis labels, so their time axes line up.
    static let axisWidth: CGFloat = 46

    let data: HistoryData
    let pointed: HistoryPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Status", comment: "Label of the strip that shows when Vitals was green, yellow or red.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Chart {
                ForEach(data.levels, id: \.start) { run in
                    RectangleMark(
                        xStart: .value("Time", max(run.start, data.domain.lowerBound)),
                        xEnd: .value("Time", min(run.end, data.domain.upperBound)),
                        yStart: .value(Plot.bottom, 0), yEnd: .value(Plot.top, 1))
                    .foregroundStyle(run.level == .ok ? Color.gray.opacity(0.25) : run.level.color)
                }
                if let pointed {
                    RuleMark(x: .value("Time", pointed.date))
                        .foregroundStyle(Color.gray)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: data.domain)
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0]) { _ in
                    AxisValueLabel { Color.clear.frame(width: Self.axisWidth, height: 1) }
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)
        }
    }
}

extension Color {
    /// The one colour of every measure, with its own step for dark windows. Green, yellow and red
    /// stay reserved for the level.
    static let chart = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x33 / 255, green: 0x8c / 255, blue: 0xed / 255, alpha: 1)
            : NSColor(srgbRed: 0x25 / 255, green: 0x7d / 255, blue: 0xe0 / 255, alpha: 1)
    })
}
