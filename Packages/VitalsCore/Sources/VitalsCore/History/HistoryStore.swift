import Foundation

/// Keeps a week of history on this Mac: one file per UTC day with a JSON object per line. Reading
/// skips lines it does not understand, and a failure to write is reported but never thrown.
public actor HistoryStore {
    public static let retention: TimeInterval = 7 * 24 * 3600

    private let folder: URL
    private var prunedDay: String?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(folder: URL = HistoryStore.defaultFolder) {
        self.folder = folder
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
    }

    public static var defaultFolder: URL {
        URL.homeDirectory.appending(path: "Library/Application Support/Vitals/History", directoryHint: .isDirectory)
    }

    public func append(_ point: HistoryPoint) {
        guard let data = try? encoder.encode(point) else { return }
        let day = Self.day(point.date)
        LogFile.append(String(decoding: data, as: UTF8.self), to: file(day))
        if prunedDay != day {
            prunedDay = day
            prune(now: point.date)
        }
    }

    /// The points since `date`, oldest first, one per minute.
    public func points(since date: Date) -> [HistoryPoint] {
        let first = Self.day(date)
        var byDate: [Date: HistoryPoint] = [:]
        for day in days() where day >= first {
            guard let data = try? Data(contentsOf: file(day)) else { continue }
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let point = try? decoder.decode(HistoryPoint.self, from: line), point.date >= date else { continue }
                // Two running copies of Vitals both write a minute; the last one counts.
                byDate[point.date] = point
            }
        }
        return byDate.values.sorted { $0.date < $1.date }
    }

    /// Deletes the day files that are wholly older than the retention.
    private func prune(now: Date) {
        let oldest = Self.day(now.addingTimeInterval(-Self.retention))
        for day in days() where day < oldest {
            try? FileManager.default.removeItem(at: file(day))
        }
    }

    /// The days with a file, oldest first. Other files in the folder are left alone.
    private func days() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}\.jsonl/) != nil }
            .map { String($0.dropLast(6)) }
            .sorted()
    }

    private func file(_ day: String) -> URL {
        folder.appending(path: "\(day).jsonl", directoryHint: .notDirectory)
    }

    private static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle().year().month().day())
    }
}
