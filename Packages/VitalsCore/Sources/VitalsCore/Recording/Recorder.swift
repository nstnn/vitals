import Foundation

/// Keeps whole recent snapshots, so the window behind a verdict can be saved and replayed.
///
/// ``DiagnosisWindow`` keeps only summaries, which cannot be replayed. Whole snapshots cost more,
/// so the recorder thins them out: it keeps every snapshot of the last `fullResolution` seconds,
/// which the swap and CPU rules read closely, and one per `spacing` before that, up to `duration`.
/// Snapshots taken between process scans share one process list, so they cost little.
public struct Recorder: Sendable {
    /// How far back snapshots are kept: as long as the diagnosis window, so a recording replays
    /// to the same findings.
    public var duration: TimeInterval
    /// Every snapshot this recent is kept.
    public var fullResolution: TimeInterval
    /// Older snapshots are kept at least this far apart.
    public var spacing: TimeInterval
    /// Oldest first.
    public private(set) var snapshots: [Snapshot] = []

    public init(
        duration: TimeInterval = Thresholds.default.longestDuration + 60,
        fullResolution: TimeInterval = 90,
        spacing: TimeInterval = 60
    ) {
        self.duration = duration
        self.fullResolution = fullResolution
        self.spacing = spacing
    }

    public mutating func append(_ snapshot: Snapshot) {
        snapshots.append(snapshot)
        let oldest = snapshot.date.addingTimeInterval(-duration)
        let dense = snapshot.date.addingTimeInterval(-fullResolution)
        var kept: [Snapshot] = []
        kept.reserveCapacity(snapshots.count)
        for entry in snapshots where entry.date >= oldest {
            if entry.date < dense, let previous = kept.last,
               entry.date.timeIntervalSince(previous.date) < spacing {
                continue
            }
            kept.append(entry)
        }
        snapshots = kept
    }
}
