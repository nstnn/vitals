import Foundation

/// Turns history points into what a chart and a list of problems show. Pure functions.
public enum HistorySummary {
    /// Merges points into spans of `span` seconds, so a week does not draw ten thousand marks.
    /// Averages stay averages and peaks stay peaks.
    public static func merge(_ points: [HistoryPoint], span: TimeInterval) -> [HistoryPoint] {
        let spans = Dictionary(grouping: points) { ($0.date.timeIntervalSince1970 / span).rounded(.down) }
        return spans.sorted { $0.key < $1.key }.map { key, points in
            var findings: [HistoryFinding] = []
            for finding in points.flatMap(\.findings) {
                let same = findings.firstIndex {
                    $0.finding.kind == finding.finding.kind && $0.groups == finding.groups
                }
                guard let same else { findings.append(finding); continue }
                if finding.finding.level >= findings[same].finding.level { findings[same] = finding }
            }
            return HistoryPoint(
                date: Date(timeIntervalSince1970: key * span),
                memoryPercent: HistoryMaker.average(points.compactMap(\.memoryPercent)),
                cpuPercent: HistoryMaker.average(points.compactMap(\.cpuPercent)),
                cpuPeakPercent: points.compactMap(\.cpuPeakPercent).max(),
                swapBytes: points.compactMap(\.swapBytes).max(),
                findings: findings.enumerated()
                    .sorted { ($0.element.finding.level, $1.offset) > ($1.element.finding.level, $0.offset) }
                    .map(\.element),
                topMemory: points.compactMap(\.topMemory).max { ($0.memoryBytes ?? 0) < ($1.memoryBytes ?? 0) },
                topCPU: points.compactMap(\.topCPU).max { ($0.cpuPercent ?? 0) < ($1.cpuPercent ?? 0) })
        }
    }

    /// Splits points where more than `gap` seconds are missing, such as while the Mac slept or
    /// Vitals was not running, so a chart does not draw a line across time nobody measured.
    public static func segments(_ points: [HistoryPoint], gap: TimeInterval) -> [[HistoryPoint]] {
        var segments: [[HistoryPoint]] = []
        for point in points {
            if let last = segments.last?.last, point.date.timeIntervalSince(last.date) <= gap {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        return segments
    }

    /// The problems in minute points, newest first. Minutes that show the same problem belong
    /// together unless it was gone for longer than `gap`.
    public static func episodes(_ points: [HistoryPoint], gap: TimeInterval = 180) -> [HistoryEpisode] {
        var open: [String: HistoryEpisode] = [:]
        var closed: [HistoryEpisode] = []
        for point in points {
            for shown in point.findings {
                let key = key(shown)
                if var episode = open[key], point.date.timeIntervalSince(episode.end) <= gap {
                    episode.end = point.date.addingTimeInterval(HistoryMaker.span)
                    if shown.finding.level >= episode.problem.finding.level,
                       (shown.finding.bytes ?? 0) >= (episode.problem.finding.bytes ?? 0) || shown.finding.kind == .diskAlmostFull {
                        episode.problem = shown
                    }
                    open[key] = episode
                } else {
                    if let ended = open[key] { closed.append(ended) }
                    open[key] = HistoryEpisode(
                        problem: shown, start: point.date, end: point.date.addingTimeInterval(HistoryMaker.span))
                }
            }
        }
        return (closed + open.values).sorted { ($0.start, $0.id) > ($1.start, $1.id) }
    }

    /// Per-group rules can show several findings of one kind at once; those stay apart.
    private static func key(_ shown: HistoryFinding) -> String {
        switch shown.finding.kind {
        case .orphanedBuild, .bloatedDevServer:
            "\(shown.finding.kind.rawValue):\(shown.groups.first?.name ?? ""):\(shown.finding.port ?? 0)"
        default:
            shown.finding.kind.rawValue
        }
    }
}

/// One problem from when it appeared until it went away.
public struct HistoryEpisode: Sendable, Hashable, Identifiable {
    /// The problem at its worst.
    public var problem: HistoryFinding
    public var start: Date
    public var end: Date

    public init(problem: HistoryFinding, start: Date, end: Date) {
        self.problem = problem
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var id: String {
        "\(problem.finding.kind.rawValue):\(problem.groups.first?.name ?? ""):\(problem.finding.port ?? 0)@\(start.timeIntervalSince1970)"
    }
}
