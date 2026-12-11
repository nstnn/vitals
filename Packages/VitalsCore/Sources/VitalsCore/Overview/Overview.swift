import Foundation

/// What the popover shows: the steadied diagnosis, a meter per key metric, and the groups worth
/// a look.
///
/// A pure function of the latest snapshot, its classification and the shown diagnosis, so
/// fixtures test it. It holds values, not sentences; the interface words them.
public struct Overview: Sendable, Hashable {
    /// The latest snapshot's time.
    public var date: Date
    public var diagnosis: Diagnosis
    public var memory: Meter?
    public var cpu: Meter?
    public var disk: Meter?
    public var battery: Meter?
    /// Groups a shown finding names come first, in finding order. Then the largest groups by
    /// memory, plus every group that keeps a quarter of a core busy, largest memory first.
    public var resourceUsers: [ResourceUser]
    /// Every group a finding names, by ID, so the interface can word the finding.
    private var findingGroups: [String: ProcessGroup]

    /// The largest groups fill the list up to this many, and at least half as many are listed
    /// besides those a finding names.
    public static let listedGroups = 6
    /// Groups that use at least this much CPU are listed whatever their memory; 100 is one core.
    public static let busyCPUPercent: Double = 25

    /// `context` decides which groups offer an action; see ``ActionPolicy``.
    public init(snapshot: Snapshot, classification: Classification, diagnosis: Diagnosis, context: ActionContext = .current) {
        date = snapshot.date
        self.diagnosis = diagnosis
        let kinds = Set(diagnosis.findings.map(\.kind))
        memory = Self.memoryMeter(snapshot.memory, exhausted: kinds.contains(.memoryExhausted))
        cpu = Self.cpuMeter(snapshot.cpu, overloaded: kinds.contains(.cpuOverloaded))
        disk = Self.diskMeter(snapshot.disk, almostFull: kinds.contains(.diskAlmostFull))
        battery = snapshot.battery?.percent.map { Meter(fraction: Double($0) / 100, level: .ok) }

        var findingGroups: [String: ProcessGroup] = [:]
        for id in diagnosis.findings.flatMap(\.groupIDs) {
            findingGroups[id] = classification.group(id: id)
        }
        self.findingGroups = findingGroups
        resourceUsers = Self.resourceUsers(
            snapshot: snapshot, classification: classification, findings: diagnosis.findings, context: context)
    }

    public var level: Level { diagnosis.level }

    /// The finding the verdict names; `nil` when all is good.
    public var headline: Finding? { diagnosis.headline }

    /// The other shown findings, most severe first.
    public var warnings: [Finding] { Array(diagnosis.findings.dropFirst()) }

    /// The groups `finding` names that are still running, in its order.
    public func groups(of finding: Finding) -> [ProcessGroup] {
        finding.groupIDs.compactMap { findingGroups[$0] }
    }

    // MARK: - Meters

    /// Used memory as Activity Monitor counts it. Red while memory is exhausted, yellow while the
    /// kernel reports elevated pressure.
    static func memoryMeter(_ memory: MemoryMetrics?, exhausted: Bool) -> Meter? {
        guard let memory, memory.totalBytes > 0 else { return nil }
        let level: Level = exhausted ? .critical : (memory.pressure == .warning || memory.pressure == .critical ? .warning : .ok)
        return Meter(fraction: Double(memory.usedBytes) / Double(memory.totalBytes), level: level)
    }

    /// CPU in use, all cores together. Red while the CPU is overloaded.
    static func cpuMeter(_ cpu: CPUMetrics?, overloaded: Bool) -> Meter? {
        guard let idle = cpu?.idlePercent else { return nil }
        return Meter(fraction: (100 - idle) / 100, level: overloaded ? .critical : .ok)
    }

    /// Used share of the startup disk, counting purgeable space as free. Yellow while it is almost full.
    static func diskMeter(_ disk: DiskMetrics?, almostFull: Bool) -> Meter? {
        guard let disk, disk.totalBytes > 0, let available = disk.availableBytes ?? disk.freeBytes else { return nil }
        let used = Double(disk.totalBytes.subtractingClamped(available)) / Double(disk.totalBytes)
        return Meter(fraction: used, level: almostFull ? .warning : .ok)
    }

    // MARK: - Resource users

    static func resourceUsers(
        snapshot: Snapshot, classification: Classification, findings: [Finding], context: ActionContext
    ) -> [ResourceUser] {
        var flagged: [ProcessGroup] = []
        var seen: Set<String> = []
        for id in findings.flatMap(\.groupIDs) where !seen.contains(id) {
            guard let group = classification.group(id: id) else { continue }
            flagged.append(group)
            seen.insert(id)
        }

        let others = classification.groups.filter { group in
            !seen.contains(group.id) && (group.memoryBytes > 0 || (group.cpuPercent ?? 0) > 0)
        }
        let largest = others.prefix(max(listedGroups - flagged.count, listedGroups / 2))
        let shown = Set(largest.map(\.id))
            .union(others.filter { ($0.cpuPercent ?? 0) >= busyCPUPercent }.map(\.id))
        // `classification.groups` is sorted by memory, so `others` keeps that order.
        let listed = flagged + others.filter { shown.contains($0.id) }

        return describe(listed, snapshot: snapshot, classification: classification, findings: findings, context: context)
    }

    /// Every group with memory or CPU use, largest memory first, for the details window. The
    /// popover's shorter list is ``resourceUsers``.
    public static func everyUser(
        snapshot: Snapshot, classification: Classification, diagnosis: Diagnosis, context: ActionContext = .current
    ) -> [ResourceUser] {
        describe(
            classification.groups.filter { $0.memoryBytes > 0 || ($0.cpuPercent ?? 0) > 0 },
            snapshot: snapshot, classification: classification, findings: diagnosis.findings, context: context)
    }

    private static func describe(
        _ groups: [ProcessGroup], snapshot: Snapshot, classification: Classification, findings: [Finding],
        context: ActionContext
    ) -> [ResourceUser] {
        let processes = Dictionary(snapshot.processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return groups.map { group in
            ResourceUser(
                group: group,
                action: processes[group.rootPID].flatMap { ActionPolicy.action(for: group, root: $0, context: context) },
                findings: findings.filter { $0.groupIDs.contains(group.id) },
                processes: group.pids
                    .compactMap { processes[$0] }
                    .sorted { ($0.memoryBytes ?? 0, $1.pid) > ($1.memoryBytes ?? 0, $0.pid) },
                owningSession: group.owningSessionID.flatMap { classification.group(id: $0) },
                uptime: max(0, snapshot.date.timeIntervalSince(group.startTime)))
        }
    }
}

/// How full one metric is, and whether a finding makes it a concern.
public struct Meter: Sendable, Hashable {
    /// 0–1.
    public var fraction: Double
    /// `ok` unless a shown finding, or the kernel for memory, says otherwise.
    public var level: Level

    public init(fraction: Double, level: Level) {
        self.fraction = min(max(fraction, 0), 1)
        self.level = level
    }
}

/// A group in the popover's list.
public struct ResourceUser: Sendable, Hashable, Identifiable {
    public var group: ProcessGroup
    /// What the row offers to do; `nil` for groups Vitals must leave alone.
    public var action: GroupAction?
    /// The shown findings that name this group, most severe first.
    public var findings: [Finding]
    /// The group's processes that the snapshot holds, largest memory first.
    public var processes: [ProcessSample]
    /// The Claude Code session the group runs under, while it runs.
    public var owningSession: ProcessGroup?
    /// How long the group's root process had run at the snapshot.
    public var uptime: TimeInterval

    public init(
        group: ProcessGroup,
        action: GroupAction? = nil,
        findings: [Finding] = [],
        processes: [ProcessSample] = [],
        owningSession: ProcessGroup? = nil,
        uptime: TimeInterval = 0
    ) {
        self.group = group
        self.action = action
        self.findings = findings
        self.processes = processes
        self.owningSession = owningSession
        self.uptime = uptime
    }

    public var id: String { group.id }

    /// The most severe finding's level; `ok` when no finding names the group.
    public var level: Level { findings.first?.level ?? .ok }
}
