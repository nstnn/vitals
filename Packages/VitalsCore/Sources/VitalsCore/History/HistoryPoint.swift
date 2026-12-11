import Foundation

/// How the Mac did over one minute, or over a longer span once points are merged for a chart.
///
/// It answers "why was my Mac slow earlier?", so besides the meters it keeps what Vitals reported
/// and the largest groups. It never holds session titles, paths or command lines.
public struct HistoryPoint: Codable, Sendable, Hashable, Identifiable {
    /// The start of the span.
    public var date: Date
    /// Average share of memory used, 0–100.
    public var memoryPercent: Double?
    /// Average and highest CPU use, all cores together, 0–100.
    public var cpuPercent: Double?
    public var cpuPeakPercent: Double?
    /// The most swap used.
    public var swapBytes: UInt64?
    /// Every problem shown during the span, most severe first.
    public var findings: [HistoryFinding]
    /// The group that used the most memory, and the one that used the most CPU.
    public var topMemory: HistoryGroup?
    public var topCPU: HistoryGroup?

    public init(
        date: Date,
        memoryPercent: Double? = nil,
        cpuPercent: Double? = nil,
        cpuPeakPercent: Double? = nil,
        swapBytes: UInt64? = nil,
        findings: [HistoryFinding] = [],
        topMemory: HistoryGroup? = nil,
        topCPU: HistoryGroup? = nil
    ) {
        self.date = date
        self.memoryPercent = memoryPercent
        self.cpuPercent = cpuPercent
        self.cpuPeakPercent = cpuPeakPercent
        self.swapBytes = swapBytes
        self.findings = findings
        self.topMemory = topMemory
        self.topCPU = topCPU
    }

    public var id: Date { date }

    /// The worst level shown during the span.
    public var level: Level { findings.map(\.finding.level).max() ?? .ok }
}

/// A problem as it was shown, with its groups' labels: their IDs mean nothing once they are gone.
public struct HistoryFinding: Codable, Sendable, Hashable {
    /// Without `groupIDs`.
    public var finding: Finding
    /// The first few groups it named.
    public var groups: [GroupLabel]
    public var groupCount: Int

    public static let keptGroups = 3

    public init(_ finding: Finding, classification: Classification?) {
        let named = finding.groupIDs.compactMap { classification?.group(id: $0)?.label }
        self.init(finding, groups: Array(named.prefix(Self.keptGroups)), groupCount: named.count)
    }

    public init(_ finding: Finding, groups: [GroupLabel] = [], groupCount: Int? = nil) {
        self.finding = finding
        self.finding.groupIDs = []
        self.groups = groups
        self.groupCount = groupCount ?? groups.count
    }
}

/// A group and how much it used at its highest.
public struct HistoryGroup: Codable, Sendable, Hashable {
    public var label: GroupLabel
    public var memoryBytes: UInt64?
    public var cpuPercent: Double?

    public init(label: GroupLabel, memoryBytes: UInt64? = nil, cpuPercent: Double? = nil) {
        self.label = label
        self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent
    }
}

/// What the interface needs to name a group, without its processes.
public struct GroupLabel: Codable, Sendable, Hashable {
    public var kind: ProcessGroup.Kind
    /// The group's ``ProcessGroup/name``: a project folder, an app or a command.
    public var name: String
    public var jvmTool: JVMTool?
    public var devServerTool: DevServerTool?
    public var service: SystemService?

    public init(
        kind: ProcessGroup.Kind, name: String, jvmTool: JVMTool? = nil, devServerTool: DevServerTool? = nil,
        service: SystemService? = nil
    ) {
        self.kind = kind
        self.name = name
        self.jvmTool = jvmTool
        self.devServerTool = devServerTool
        self.service = service
    }
}

extension ProcessGroup {
    public var label: GroupLabel {
        GroupLabel(kind: kind, name: name, jvmTool: jvmTool, devServerTool: devServerTool, service: service)
    }
}
