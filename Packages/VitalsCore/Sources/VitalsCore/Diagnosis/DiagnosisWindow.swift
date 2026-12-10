import Foundation

/// A rolling window of recent snapshots, reduced to what the diagnosis rules read over time.
///
/// Keeping whole snapshots for ten minutes would cost megabytes of process lists, so each entry
/// keeps the global metrics and a small summary per group. Only the latest classification is
/// kept whole.
public struct DiagnosisWindow: Sendable {
    public struct Entry: Sendable, Hashable {
        public var date: Date
        public var memory: MemoryMetrics?
        public var cpu: CPUMetrics?
        public var groups: [String: GroupSummary]
    }

    public struct GroupSummary: Sendable, Hashable {
        public var kind: ProcessGroup.Kind
        public var cpuPercent: Double?
        public var owningSessionID: String?
    }

    /// Oldest first.
    public private(set) var entries: [Entry] = []
    public private(set) var latest: Snapshot?
    public private(set) var classification: Classification?
    /// How much history is kept.
    public var duration: TimeInterval

    public init(duration: TimeInterval = Thresholds.default.longestDuration + 60) {
        self.duration = duration
    }

    /// A window holding `snapshots`, which must be in time order.
    public init(_ snapshots: [Snapshot], duration: TimeInterval = Thresholds.default.longestDuration + 60) {
        self.init(duration: duration)
        for snapshot in snapshots { append(snapshot) }
    }

    /// Adds a snapshot and drops entries older than `duration`. Pass the classification when the
    /// caller already has it, for example because the processes were not scanned again.
    public mutating func append(_ snapshot: Snapshot, classification: Classification? = nil) {
        let classification = classification ?? Classifier.classify(snapshot)
        var groups: [String: GroupSummary] = [:]
        if let last = entries.last, classification == self.classification {
            // Between process scans the groups repeat: share the previous entry's storage instead
            // of keeping a copy per sample, which cost about 10 MB over the window.
            groups = last.groups
        } else {
            for group in classification.groups {
                groups[group.id] = GroupSummary(
                    kind: group.kind, cpuPercent: group.cpuPercent, owningSessionID: group.owningSessionID)
            }
        }
        entries.append(Entry(date: snapshot.date, memory: snapshot.memory, cpu: snapshot.cpu, groups: groups))
        latest = snapshot
        self.classification = classification

        let cutoff = snapshot.date.addingTimeInterval(-duration)
        if let keep = entries.firstIndex(where: { $0.date >= cutoff }), keep > 0 {
            entries.removeFirst(keep)
        }
    }

    // MARK: - Queries for rules

    /// Entries from `duration` before the latest up to the latest, oldest first.
    func recent(_ duration: TimeInterval) -> ArraySlice<Entry> {
        guard let last = entries.last else { return [] }
        let start = last.date.addingTimeInterval(-duration)
        let first = entries.firstIndex { $0.date >= start } ?? entries.endIndex
        return entries[first...]
    }

    /// How long `condition` has held without a break up to the latest entry: the time from the
    /// earliest entry of the unbroken run to the latest. `nil` when it does not hold now.
    func heldDuration(_ condition: (Entry) -> Bool) -> TimeInterval? {
        guard let last = entries.last, condition(last) else { return nil }
        var start = last.date
        for entry in entries.reversed() {
            guard condition(entry) else { break }
            start = entry.date
        }
        return last.date.timeIntervalSince(start)
    }

    /// The session that owned group `id` in any entry, newest first. A build keeps its owner after
    /// the session exits, although its parent is then `launchd`.
    func owningSession(of id: String) -> String? {
        for entry in entries.reversed() {
            if let owner = entry.groups[id]?.owningSessionID { return owner }
        }
        return nil
    }
}
