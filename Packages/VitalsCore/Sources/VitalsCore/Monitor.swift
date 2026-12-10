import Foundation
import Observation

/// Samples the Mac on a schedule and publishes the latest snapshot to the interface.
///
/// Global metrics are sampled every `interval`; the process list, which costs several times
/// more, every `processInterval`. It also samples right away when the kernel reports a memory
/// pressure or thermal change. Every sample is classified and diagnosed over a rolling window.
@MainActor
@Observable
public final class Monitor {
    public private(set) var snapshot: Snapshot?
    /// The groups of the latest process scan.
    public private(set) var classification: Classification?
    /// The steadied diagnosis: what the icon and verdict show.
    public private(set) var diagnosis = Diagnosis(date: .distantPast, findings: [])
    public let interval: Duration
    public let processInterval: Duration
    public let thresholds: Thresholds

    @ObservationIgnored private let sampler: Sampler
    @ObservationIgnored private var window: DiagnosisWindow
    @ObservationIgnored private var hysteresis: Hysteresis
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastSampleStart: ContinuousClock.Instant?
    @ObservationIgnored private var lastProcessScan: ContinuousClock.Instant?
    @ObservationIgnored private var pressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var thermalObserver: (any NSObjectProtocol)?

    public init(
        interval: Duration = .seconds(3),
        processInterval: Duration = .seconds(10),
        options: Sampler.Options = .classifying(),
        thresholds: Thresholds = .default
    ) {
        self.interval = interval
        self.processInterval = processInterval
        self.thresholds = thresholds
        self.sampler = Sampler(options: options)
        self.window = DiagnosisWindow(duration: thresholds.longestDuration + 60)
        self.hysteresis = Hysteresis(thresholds)
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sampleNow(forcingProcessScan: false)
                try? await Task.sleep(for: self.interval)
            }
        }
        observeSystemEvents()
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
        if let lastSampleStart, lastSampleStart.duration(to: .now) < .seconds(1) { return }
        Task { await sampleNow(forcingProcessScan: true) }
    }

    private func sampleNow(forcingProcessScan: Bool) async {
        let now = ContinuousClock.now
        lastSampleStart = now
        // Half a tick of slack, so a 10 s process interval on 3 s ticks scans every 9 s, not 12 s.
        let scanDue = lastProcessScan.map { $0.duration(to: now) >= processInterval - interval / 2 } ?? true
        let scanning = forcingProcessScan || scanDue
        if scanning { lastProcessScan = now }
        let snapshot = await sampler.sample(scanningProcesses: scanning)
        // Between scans the snapshot repeats the last process list, so its groups are unchanged.
        let classification = scanning || self.classification?.groups.isEmpty != false
            ? Classifier.classify(snapshot) : self.classification!
        window.append(snapshot, classification: classification)
        self.snapshot = snapshot
        self.classification = classification
        diagnosis = hysteresis.update(Diagnostician.diagnose(window, thresholds: thresholds))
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
