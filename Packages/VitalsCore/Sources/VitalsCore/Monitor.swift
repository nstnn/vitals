import Foundation
import Observation

/// Samples the Mac on a schedule and publishes the latest snapshot to the interface.
///
/// Global metrics are sampled every `interval`; the process list, which costs several times
/// more, every `processInterval`, or every `interval` while ``isWatched``. It also samples right
/// away when the kernel reports a memory pressure or thermal change. Every sample is classified
/// and diagnosed over a rolling window.
@MainActor
@Observable
public final class Monitor {
    public private(set) var snapshot: Snapshot?
    /// The groups of the latest process scan.
    public private(set) var classification: Classification?
    /// The steadied diagnosis: what the icon and verdict show.
    public private(set) var diagnosis = Diagnosis(date: .distantPast, findings: [])
    /// The shown diagnosis's level; `nil` until the first sample. Set only when it changes, so the
    /// menu bar icon is not redrawn on every sample.
    public private(set) var level: Level?
    /// What the popover shows; `nil` until the first sample.
    public private(set) var overview: Overview?
    /// Stop and Quit actions the user confirmed, and how they went.
    public let actions: ActionRunner
    /// The places that show live data right now. While there is one, the process list is scanned
    /// every `interval`, so the list stays current.
    @ObservationIgnored public var viewers: Set<Viewer> = []
    public var isWatched: Bool { !viewers.isEmpty }
    public let interval: Duration
    public let processInterval: Duration
    public let thresholds: Thresholds
    /// Where changes of the shown findings are written; `nil` writes nothing.
    public let diagnosisLog: DiagnosisLog?
    /// Where a point per minute is kept; `nil` keeps no history.
    public let history: HistoryStore?
    /// The newest point given to `history`, so an open chart can grow.
    public private(set) var latestHistoryPoint: HistoryPoint?

    @ObservationIgnored private let sampler: Sampler
    @ObservationIgnored private var window: DiagnosisWindow
    @ObservationIgnored private var recorder: Recorder
    @ObservationIgnored private var historyMaker = HistoryMaker()
    @ObservationIgnored private var hysteresis: Hysteresis
    /// The finding IDs of the last line in `diagnosisLog`.
    @ObservationIgnored private var loggedFindings: [String]?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastSampleStart: ContinuousClock.Instant?
    @ObservationIgnored private var lastProcessScan: ContinuousClock.Instant?
    @ObservationIgnored private var pressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var thermalObserver: (any NSObjectProtocol)?
    /// Set by ``init(replaying:thresholds:)``: the monitor shows a recorded window and never samples.
    @ObservationIgnored private var isReplay = false

    public init(
        interval: Duration = .seconds(3),
        processInterval: Duration = .seconds(10),
        options: Sampler.Options = .classifying(),
        thresholds: Thresholds = .default,
        diagnosisLog: DiagnosisLog? = nil,
        history: HistoryStore? = nil
    ) {
        self.interval = interval
        self.processInterval = processInterval
        self.thresholds = thresholds
        self.diagnosisLog = diagnosisLog
        self.history = history
        self.sampler = Sampler(options: options)
        self.window = DiagnosisWindow(duration: thresholds.longestDuration + 60)
        self.recorder = Recorder(duration: thresholds.longestDuration + 60)
        self.hysteresis = Hysteresis(thresholds)
        self.actions = ActionRunner()
        // Scan again at once, so a stopped group leaves the list.
        actions.onFinish = { [weak self] in self?.refresh() }
    }

    /// A monitor that shows a recorded window, such as a diagnosis fixture, instead of this Mac.
    /// It diagnoses the whole window at once, without hysteresis, and never samples. Actions are
    /// off: the recording's pids and apps are not this Mac's. `history` is only shown, never
    /// written.
    public convenience init(replaying snapshots: [Snapshot], thresholds: Thresholds = .default, history: HistoryStore? = nil) {
        self.init(thresholds: thresholds, history: history)
        isReplay = true
        actions.isEnabled = false
        for snapshot in snapshots {
            window.append(snapshot)
            recorder.append(snapshot)
        }
        guard let snapshot = window.latest, let classification = window.classification else { return }
        publish(snapshot, classification, Diagnostician.diagnose(window, thresholds: thresholds))
    }

    /// Replays a JSON array of snapshots, oldest first, such as a fixture's `window.json`.
    public convenience init(replayingContentsOf url: URL, thresholds: Thresholds = .default, history: HistoryStore? = nil) throws {
        let snapshots = try Snapshot.jsonDecoder().decode([Snapshot].self, from: Data(contentsOf: url))
        self.init(replaying: snapshots, thresholds: thresholds, history: history)
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil, !isReplay else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sampleNow(forcingProcessScan: false)
                try? await Task.sleep(for: self.interval)
            }
        }
        observeSystemEvents()
        diagnosisLog?.appendStart()
        loggedFindings = nil
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        pressureSource?.cancel()
        pressureSource = nil
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
        }
        thermalObserver = nil
    }

    /// Samples everything now, for example when the popover opens, unless a sample started within
    /// the last second: rates over a shorter interval are noise.
    public func refresh() {
        guard !isReplay else { return }
        if let lastSampleStart, lastSampleStart.duration(to: .now) < .seconds(1) { return }
        Task { await sampleNow(forcingProcessScan: true) }
    }

    private func sampleNow(forcingProcessScan: Bool) async {
        let now = ContinuousClock.now
        lastSampleStart = now
        // Half a tick of slack, so a 10 s process interval on 3 s ticks scans every 9 s, not 12 s.
        let scanEvery = isWatched ? interval : processInterval
        let scanDue = lastProcessScan.map { $0.duration(to: now) >= scanEvery - interval / 2 } ?? true
        let scanning = forcingProcessScan || scanDue
        if scanning { lastProcessScan = now }
        let snapshot = await sampler.sample(scanningProcesses: scanning)
        // Between scans the snapshot repeats the last process list, so its groups are unchanged.
        let classification = scanning || self.classification?.groups.isEmpty != false
            ? Classifier.classify(snapshot) : self.classification!
        window.append(snapshot, classification: classification)
        recorder.append(snapshot)
        let diagnosis = hysteresis.update(Diagnostician.diagnose(window, thresholds: thresholds))
        publish(snapshot, classification, diagnosis)
        log(diagnosis, classification, snapshot)
        if let history, let point = historyMaker.add(snapshot, classification: classification, diagnosis: diagnosis) {
            latestHistoryPoint = point
            Task { await history.append(point) }
        }
    }

    /// Somewhere that shows live data.
    public enum Viewer: Sendable {
        case popover, window
    }

    /// The recent snapshots and the verdict shown for them, to save when a verdict looks wrong.
    /// `nil` before the first sample.
    public func recording() -> Recording? {
        guard !recorder.snapshots.isEmpty else { return nil }
        return Recording(snapshots: recorder.snapshots, shown: Verdict(diagnosis, classification: classification))
    }

    /// Writes a line when the shown findings change, not when only their values do.
    private func log(_ diagnosis: Diagnosis, _ classification: Classification, _ snapshot: Snapshot) {
        guard let diagnosisLog else { return }
        let ids = diagnosis.findings.map(\.id)
        guard ids != loggedFindings else { return }
        loggedFindings = ids
        diagnosisLog.append(diagnosis, classification: classification, snapshot: snapshot)
    }

    func publish(_ snapshot: Snapshot, _ classification: Classification, _ diagnosis: Diagnosis) {
        self.snapshot = snapshot
        self.classification = classification
        self.diagnosis = diagnosis
        if level != diagnosis.level { level = diagnosis.level }
        overview = Overview(snapshot: snapshot, classification: classification, diagnosis: diagnosis)
        actions.keepOnly(Set(classification.groups.map(\.id)))
    }

    /// What a view shows, read together. SwiftUI keeps the views of a closed popover or window and
    /// updates them on every sample, so a view holds on to one of these while it is closed and
    /// reads the monitor only while it is open.
    public struct Shown {
        public let snapshot: Snapshot
        public let classification: Classification
        public let diagnosis: Diagnosis
        public let overview: Overview
    }

    /// `nil` until the first sample.
    public var shown: Shown? {
        guard let snapshot, let classification, let overview else { return nil }
        return Shown(snapshot: snapshot, classification: classification, diagnosis: diagnosis, overview: overview)
    }

    private func observeSystemEvents() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        source.resume()
        pressureSource = source

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
}
