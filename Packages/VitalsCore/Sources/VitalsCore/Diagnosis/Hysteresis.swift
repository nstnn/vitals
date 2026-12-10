/// Steadies a stream of diagnoses so the icon does not flicker.
///
/// Each finding is followed by its ``Finding/id``. A new finding is shown once it appears in
/// `scansToRise` consecutive diagnoses and stays until it is missing from `scansToFall`
/// consecutive ones. While it stays, it shows its last values. The level follows the shown
/// findings, so it always matches the headline.
public struct Hysteresis: Sendable {
    private struct Track: Sendable {
        var finding: Finding
        var present = 0
        var absent = 0
        var shown = false
    }

    public var scansToRise: Int
    public var scansToFall: Int
    private var tracks: [String: Track] = [:]

    public init(scansToRise: Int = Thresholds.default.scansToRise, scansToFall: Int = Thresholds.default.scansToFall) {
        self.scansToRise = max(1, scansToRise)
        self.scansToFall = max(1, scansToFall)
    }

    public init(_ thresholds: Thresholds) {
        self.init(scansToRise: thresholds.scansToRise, scansToFall: thresholds.scansToFall)
    }

    /// Takes the next raw diagnosis and returns what to show.
    public mutating func update(_ diagnosis: Diagnosis) -> Diagnosis {
        let current = Dictionary(diagnosis.findings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, finding) in current {
            var track = tracks[id] ?? Track(finding: finding)
            track.finding = finding
            track.present += 1
            track.absent = 0
            if track.present >= scansToRise { track.shown = true }
            tracks[id] = track
        }
        for id in tracks.keys where current[id] == nil {
            var track = tracks[id]!
            track.present = 0
            track.absent += 1
            if !track.shown || track.absent >= scansToFall {
                tracks[id] = nil
            } else {
                tracks[id] = track
            }
        }
        return Diagnosis(date: diagnosis.date, findings: tracks.values.filter(\.shown).map(\.finding))
    }

    public mutating func reset() {
        tracks = [:]
    }
}
