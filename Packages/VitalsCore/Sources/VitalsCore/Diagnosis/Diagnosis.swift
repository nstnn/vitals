import Foundation

/// How the Mac is doing: the colour of the menu bar icon.
public enum Level: String, Codable, Sendable, CaseIterable, Comparable {
    /// Green: nothing to report.
    case ok
    /// Yellow: something wastes resources or will cause trouble.
    case warning
    /// Red: the Mac is slow right now.
    case critical

    public static func < (lhs: Level, rhs: Level) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// One problem a diagnosis rule found. The interface turns it into a sentence; the values here
/// are what that sentence needs.
public struct Finding: Codable, Sendable, Hashable, Identifiable {
    /// The rules, in the order they rank among findings of the same level.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Memory pressure is critical, or swap is nearly full and growing. Groups: the cause.
        case memoryExhausted
        /// CPU idle stayed near zero. Groups: the cause.
        case cpuOverloaded
        /// Several Next.js builds run at once. Groups: the builds.
        case parallelNextBuilds
        /// A build is still running although its Claude Code session is idle or gone.
        /// Groups: the build.
        case orphanedBuild
        /// A dev server has run for hours and grown large. Groups: the server.
        case bloatedDevServer
        /// Several idle Claude Code sessions hold memory. Groups: the sessions.
        case idleSessions
        /// The Storage pane of System Settings keeps measuring files. Groups: its services.
        case storageScan
        /// Spotlight keeps indexing. Groups: its processes.
        case spotlightIndexing
        /// The camera is on. Groups: the camera daemons.
        case cameraInUse
        /// The startup disk is almost full, which also slows swapping.
        case diskAlmostFull
        /// The Mac is hot and throttled.
        case thermalThrottling
    }

    public var kind: Kind
    public var level: Level
    /// The groups the finding is about, from the latest classification; see each ``Kind``.
    public var groupIDs: [String]
    /// How many things it counts: builds or sessions.
    public var count: Int?
    /// Memory of `groupIDs` together, or free disk space for ``Kind/diskAlmostFull``.
    public var bytes: UInt64?
    /// CPU of `groupIDs` together; 100 means one full core.
    public var cpuPercent: Double?
    /// The dev server's port.
    public var port: UInt16?
    /// How long the condition or the subject has lasted: the server's uptime, for example.
    public var duration: TimeInterval?

    public init(
        kind: Kind,
        level: Level,
        groupIDs: [String] = [],
        count: Int? = nil,
        bytes: UInt64? = nil,
        cpuPercent: Double? = nil,
        port: UInt16? = nil,
        duration: TimeInterval? = nil
    ) {
        self.kind = kind
        self.level = level
        self.groupIDs = groupIDs
        self.count = count
        self.bytes = bytes
        self.cpuPercent = cpuPercent
        self.port = port
        self.duration = duration
    }

    /// Stable across diagnoses: the kind, plus the subject for rules that can fire once per group.
    /// A finding whose cause changes keeps its ID, so hysteresis follows the problem, not the cause.
    public var id: String {
        switch kind {
        case .orphanedBuild, .bloatedDevServer: "\(kind.rawValue):\(groupIDs.joined(separator: ","))"
        default: kind.rawValue
        }
    }
}

/// The result of diagnosing a window of snapshots.
public struct Diagnosis: Codable, Sendable, Hashable {
    public var date: Date
    /// Most severe first; within a level, in rule order.
    public var findings: [Finding]

    public init(date: Date, findings: [Finding]) {
        self.date = date
        self.findings = findings.sorted(by: Self.ranks)
    }

    /// The highest level among the findings; `ok` without findings.
    public var level: Level { findings.first?.level ?? .ok }

    /// The finding the verdict names; `nil` when all is good.
    public var headline: Finding? { findings.first }

    static func ranks(_ lhs: Finding, _ rhs: Finding) -> Bool {
        if lhs.level != rhs.level { return lhs.level > rhs.level }
        let left = Finding.Kind.allCases.firstIndex(of: lhs.kind)!
        let right = Finding.Kind.allCases.firstIndex(of: rhs.kind)!
        if left != right { return left < right }
        return lhs.id < rhs.id
    }
}
