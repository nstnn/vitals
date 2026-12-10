import Foundation

/// A diagnosis reduced to what a fixture checks: the level and the findings in order, each naming
/// its groups by root PID, which stays the same when a recording is replayed.
///
/// This is the shape of a fixture's `expected.json` and of a recording's `shown.json`.
public struct Verdict: Codable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public var kind: Finding.Kind
        public var rootPIDs: [Int32]?
        public var count: Int?
        public var port: UInt16?

        public init(kind: Finding.Kind, rootPIDs: [Int32]? = nil, count: Int? = nil, port: UInt16? = nil) {
            self.kind = kind
            self.rootPIDs = rootPIDs
            self.count = count
            self.port = port
        }
    }

    public var level: Level
    public var findings: [Item]

    public init(level: Level, findings: [Item]) {
        self.level = level
        self.findings = findings
    }

    /// Names each finding's groups by the root PID they have in `classification`.
    public init(_ diagnosis: Diagnosis, classification: Classification?) {
        level = diagnosis.level
        findings = diagnosis.findings.map { finding in
            let roots = finding.groupIDs.compactMap { classification?.group(id: $0)?.rootPID }
            return Item(kind: finding.kind, rootPIDs: roots.isEmpty ? nil : roots,
                        count: finding.count, port: finding.port)
        }
    }

    /// What the rules find in `snapshots` replayed at once, without hysteresis.
    public static func replaying(_ snapshots: [Snapshot], thresholds: Thresholds = .default) -> Verdict {
        let window = DiagnosisWindow(snapshots, duration: thresholds.longestDuration + 60)
        return Verdict(Diagnostician.diagnose(window, thresholds: thresholds), classification: window.classification)
    }

    /// One line per finding, for reports.
    public var lines: [String] {
        ["level \(level.rawValue)"] + findings.map { item in
            var parts = [item.kind.rawValue]
            if let roots = item.rootPIDs { parts.append("pids " + roots.map(String.init).joined(separator: ",")) }
            if let count = item.count { parts.append("count \(count)") }
            if let port = item.port { parts.append(":\(port)") }
            return "- " + parts.joined(separator: " · ")
        }
    }
}
