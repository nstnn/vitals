import Foundation

/// Appends a line to `~/Library/Logs/Vitals/diagnosis.log` each time the shown findings change,
/// so a week of verdicts can be read back while tuning thresholds. A failure to write is ignored.
///
/// Each line holds tab-separated fields: the time (ISO 8601, UTC), then either `start` and the
/// app's path when monitoring starts, or the level, the findings separated by `; ` with their
/// values and groups (`idleSessions: count 3 · 2.1 GB · web, api, docs`), and the Mac's state
/// (`pressure normal · swap 6.6/8.0 GB · used 9.1 GB · CPU idle 45%`), so a verdict can be checked
/// against it later. Only a change in which findings show writes a line, not a change in values.
public struct DiagnosisLog: Sendable {
    public var url: URL

    public init(url: URL = DiagnosisLog.defaultURL) {
        self.url = url
    }

    public static var defaultURL: URL {
        URL.homeDirectory.appending(path: "Library/Logs/Vitals/diagnosis.log", directoryHint: .notDirectory)
    }

    public func appendStart(date: Date = Date()) {
        LogFile.append([Self.timestamp(date), "start", Bundle.main.bundlePath].joined(separator: "\t"), to: url)
    }

    public func append(_ diagnosis: Diagnosis, classification: Classification?, snapshot: Snapshot?) {
        LogFile.append(Self.line(diagnosis, classification: classification, snapshot: snapshot), to: url)
    }

    static func line(_ diagnosis: Diagnosis, classification: Classification?, snapshot: Snapshot?) -> String {
        let findings = diagnosis.findings.map { finding in
            var parts: [String] = []
            if let count = finding.count { parts.append("count \(count)") }
            if let bytes = finding.bytes { parts.append(gigabytes(bytes)) }
            if let cpu = finding.cpuPercent { parts.append(String(format: "CPU %.0f%%", cpu)) }
            if let port = finding.port { parts.append(":\(port)") }
            if let duration = finding.duration { parts.append(String(format: "%.0f min", duration / 60)) }
            let names = finding.groupIDs.map { classification?.group(id: $0)?.name ?? $0 }
            if !names.isEmpty {
                let shown = names.prefix(5).joined(separator: ", ")
                parts.append(names.count > 5 ? shown + " +\(names.count - 5)" : shown)
            }
            let subject = finding.level == diagnosis.level ? finding.kind.rawValue
                : "\(finding.kind.rawValue) (\(finding.level.rawValue))"
            return parts.isEmpty ? subject : "\(subject): " + parts.joined(separator: " · ")
        }
        return [timestamp(diagnosis.date), diagnosis.level.rawValue, findings.joined(separator: "; "),
                snapshot.map(state) ?? ""]
            .map { $0.replacing(/[\t\r\n]/, with: " ") }
            .joined(separator: "\t")
    }

    /// The global values the memory and CPU rules read.
    static func state(_ snapshot: Snapshot) -> String {
        var parts: [String] = []
        if let memory = snapshot.memory {
            if let pressure = memory.pressure { parts.append("pressure \(pressure.rawValue)") }
            if let swap = memory.swap {
                parts.append("swap " + String(format: "%.1f/%.1f GB", Double(swap.usedBytes) / Double(1 << 30),
                                               Double(swap.totalBytes) / Double(1 << 30)))
            }
            parts.append("used " + gigabytes(memory.usedBytes))
        }
        if let idle = snapshot.cpu?.idlePercent { parts.append(String(format: "CPU idle %.0f%%", idle)) }
        return parts.joined(separator: " · ")
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// With a dot, whatever the locale, so lines read the same on every Mac.
    private static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / Double(1 << 30))
    }
}

/// Appends lines to a log file, creating it and its folder when missing.
enum LogFile {
    static func append(_ line: String, to url: URL) {
        let data = Data((line + "\n").utf8)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url)
                return
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            FileHandle.standardError.write(Data("Vitals could not write \(url.lastPathComponent): \(error)\n".utf8))
        }
    }
}
