import Foundation

/// Sums up samples into one ``HistoryPoint`` per clock minute.
struct HistoryMaker {
    static let span: TimeInterval = 60

    private var start: Date?
    private var memory: [Double] = []
    private var cpu: [Double] = []
    private var swap: UInt64?
    /// The shown findings by ID, with their latest values at their worst level.
    private var findings: [String: HistoryFinding] = [:]
    private var topMemory: HistoryGroup?
    private var topCPU: HistoryGroup?

    /// Adds a sample. Returns the finished point when the sample opens a new minute.
    mutating func add(_ snapshot: Snapshot, classification: Classification, diagnosis: Diagnosis) -> HistoryPoint? {
        let seconds = snapshot.date.timeIntervalSince1970
        let minute = Date(timeIntervalSince1970: (seconds / Self.span).rounded(.down) * Self.span)
        var finished: HistoryPoint?
        if minute != start {
            finished = point()
            self = HistoryMaker()
            start = minute
        }

        if let metrics = snapshot.memory, metrics.totalBytes > 0 {
            memory.append(Double(metrics.usedBytes) / Double(metrics.totalBytes) * 100)
            if let used = metrics.swap?.usedBytes { swap = max(swap ?? 0, used) }
        }
        if let idle = snapshot.cpu?.idlePercent { cpu.append(100 - idle) }
        for finding in diagnosis.findings {
            if let known = findings[finding.id], known.finding.level > finding.level { continue }
            findings[finding.id] = HistoryFinding(finding, classification: classification)
        }
        if let group = classification.groups.first, group.memoryBytes > (topMemory?.memoryBytes ?? 0) {
            topMemory = HistoryGroup(label: group.label, memoryBytes: group.memoryBytes)
        }
        if let group = classification.groups.max(by: { ($0.cpuPercent ?? 0) < ($1.cpuPercent ?? 0) }),
           let percent = group.cpuPercent, percent > (topCPU?.cpuPercent ?? 0) {
            topCPU = HistoryGroup(label: group.label, cpuPercent: Self.rounded(percent))
        }
        return finished
    }

    private func point() -> HistoryPoint? {
        guard let start, !memory.isEmpty || !cpu.isEmpty else { return nil }
        // `Diagnosis` sorts by severity.
        let sorted = Diagnosis(date: start, findings: findings.map { id, shown in
            var finding = shown.finding
            finding.groupIDs = [id]
            return finding
        })
        return HistoryPoint(
            date: start,
            memoryPercent: Self.average(memory),
            cpuPercent: Self.average(cpu),
            cpuPeakPercent: cpu.max().map(Self.rounded),
            swapBytes: swap,
            findings: sorted.findings.compactMap { findings[$0.groupIDs[0]] },
            topMemory: topMemory,
            topCPU: topCPU)
    }

    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : rounded(values.reduce(0, +) / Double(values.count))
    }

    /// One decimal is all a chart can show, and keeps the files small.
    static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}
