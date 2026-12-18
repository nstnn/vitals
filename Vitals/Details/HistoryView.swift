import SwiftUI
import VitalsCore

/// How far back the charts go.
enum HistoryRange: String, CaseIterable, Identifiable {
    case hour, day, week

    var id: Self { self }

    var duration: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        }
    }

    /// The time one mark covers, which keeps every range at 60 to 340 marks.
    var span: TimeInterval {
        switch self {
        case .hour: 60
        case .day: 300
        case .week: 1800
        }
    }

    var title: String {
        switch self {
        case .hour: String(localized: "Last Hour", comment: "History range.")
        case .day: String(localized: "Last 24 Hours", comment: "History range.")
        case .week: String(localized: "Last 7 Days", comment: "History range.")
        }
    }
}

/// A range of history, prepared once so that moving the pointer over a chart stays cheap.
struct HistoryData {
    let range: HistoryRange
    /// One point a minute.
    let minutes: [HistoryPoint]
    let domain: ClosedRange<Date>
    let points: [HistoryPoint]
    let segments: [[HistoryPoint]]
    let episodes: [HistoryEpisode]
    /// Stretches of the same level, so the status strip has no seams.
    let levels: [(start: Date, end: Date, level: Level)]

    init(range: HistoryRange, minutes: [HistoryPoint], now: Date = .now) {
        self.range = range
        domain = now.addingTimeInterval(-range.duration)...now
        self.minutes = minutes.filter { [domain] in $0.date >= domain.lowerBound }
        points = HistorySummary.merge(self.minutes, span: range.span)
        // Two and a half marks: one missing mark is jitter, more is a gap.
        segments = HistorySummary.segments(points, gap: range.span * 2.5)
        episodes = HistorySummary.episodes(self.minutes)
        var levels: [(start: Date, end: Date, level: Level)] = []
        for point in points {
            let end = point.date.addingTimeInterval(range.span)
            if let last = levels.last, last.level == point.level, last.end == point.date {
                levels[levels.count - 1].end = end
            } else {
                levels.append((point.date, end, point.level))
            }
        }
        self.levels = levels
    }

    /// The mark under the pointer, or `nil` where nothing was measured.
    func point(at date: Date) -> HistoryPoint? {
        let nearest = points.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
        guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= range.span * 1.5 else { return nil }
        return nearest
    }
}

/// Charts of memory, CPU and swap, what used the most at the pointed time, and the problems
/// Vitals showed.
struct HistoryView: View {
    let monitor: Monitor
    @State private var range = HistoryRange.day
    @State private var data: HistoryData?
    @State private var pointedDate: Date?
    /// Off while the window is closed, when its charts need not grow.
    @State private var isOpen = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(selection: $range) {
                    ForEach(HistoryRange.allCases) { Text(verbatim: $0.title).tag($0) }
                } label: {
                    Text("Range", comment: "Label of the history range picker, for VoiceOver.")
                }
                .labelsHidden()
                .fixedSize()
                if let data {
                    if let latest = data.points.last {
                        HistoryReadout(
                            point: pointedDate.flatMap(data.point(at:)) ?? latest, span: data.range.span)
                        HistoryCharts(data: data, pointedDate: $pointedDate)
                            .opacity(data.range == range ? 1 : 0.5)
                        EpisodesView(episodes: data.episodes)
                    } else {
                        ContentUnavailableView {
                            Label {
                                Text("No history yet", comment: "Shown when nothing was measured in the range.")
                            } icon: {
                                Image(systemName: "chart.xyaxis.line")
                            }
                        } description: {
                            Text("Vitals adds a point every minute while it runs and keeps them for 7 days on this Mac.",
                                 comment: "Under No history yet.")
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: range) { await load() }
        .onAppear { isOpen = true }
        .onDisappear { isOpen = false }
        .onChange(of: isOpen ? monitor.latestHistoryPoint : nil) { _, point in
            guard let point, let data, data.range == range, point.date > data.minutes.last?.date ?? .distantPast else { return }
            self.data = HistoryData(range: range, minutes: data.minutes + [point])
        }
    }

    private func load() async {
        let range = range
        let minutes = await monitor.history?.points(since: .now.addingTimeInterval(-range.duration)) ?? []
        guard !Task.isCancelled else { return }
        pointedDate = nil
        data = HistoryData(range: range, minutes: minutes)
    }
}

/// The values at the pointed time, or the latest ones. Its place and height are fixed, so nothing
/// moves while the pointer does.
struct HistoryReadout: View {
    let point: HistoryPoint
    let span: TimeInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: point.level.symbolName)
                    .foregroundStyle(point.level.color)
                    .accessibilityHidden(true)
                Text(verbatim: (point.date..<point.date.addingTimeInterval(span)).formatted(date: .abbreviated, time: .shortened))
                    .font(.headline)
                Text(verbatim: point.findings.first.map { Wording.title($0.finding) } ?? Wording.allGood)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                row("Most memory", point.topMemory, point.topMemory?.memoryBytes.map(Format.memory))
                row("Most CPU", point.topCPU, point.topCPU?.cpuPercent.map(Format.cpu))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: LocalizedStringKey, _ group: HistoryGroup?, _ value: String?) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(verbatim: Format.join(group.map { Wording.title($0.label) }, value) ?? "—")
                .truncationMode(.middle)
        }
    }
}

/// The problems in the range, newest first.
struct EpisodesView: View {
    let episodes: [HistoryEpisode]
    @State private var showsAll = false
    private let shown = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Problems")
            if episodes.isEmpty {
                Text("None in this time", comment: "Under the Problems heading when Vitals showed no problem in the range.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            ForEach(showsAll ? episodes : Array(episodes.prefix(shown))) { episode in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: episode.problem.finding.level.symbolName)
                        .foregroundStyle(episode.problem.finding.level.color)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: Wording.title(episode.problem.finding))
                        if let detail = Wording.pastDetail(episode.problem) {
                            Text(verbatim: detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: episode.start.formatted(date: .abbreviated, time: .shortened))
                        Text(verbatim: Format.duration(episode.duration))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
            }
            if !showsAll, episodes.count > shown {
                Button {
                    showsAll = true
                } label: {
                    Text("Show \(episodes.count - shown) more", comment: "Button under the list of past problems.")
                }
                .buttonStyle(.link)
                .padding(.horizontal, 6)
            }
        }
    }
}
