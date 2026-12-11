import Foundation

/// Processes the user recognizes as one thing: a Claude Code session, a build, an app with its
/// helpers, a system service, or a command run from a shell.
///
/// Built by ``Classifier`` from one process scan. Every process belongs to exactly one group.
public struct ProcessGroup: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A Claude Code session with its MCP servers, shells and commands.
        case claudeSession
        case nextBuild
        case devServer
        /// A Maven or Gradle build, test run, or daemon.
        case jvmBuild
        /// An app with its helper processes.
        case app
        /// A known macOS service; see ``SystemService``.
        case systemService
        /// Everything else: a command run from a shell, or a process tree no rule matches.
        case other
    }

    /// Stable across scans while the group's root process lives, so diagnosis can follow a group
    /// over time. Apps are keyed by bundle path and services by name, so they keep their ID
    /// when they restart.
    public var id: String
    public var kind: Kind
    /// A plain label from the data: the project folder for sessions, builds and servers, the app
    /// name, or the process name. The interface combines it with the kind.
    public var name: String
    /// What the user calls a Claude Code session, when it has a name. Shown on screen only: logs
    /// and history keep ``name``, because a title can say what the work is about.
    public var title: String?
    /// The process the group is anchored at: the session's `claude`, the build's or server's
    /// first process, the app's main executable, or the shell command.
    public var rootPID: Int32
    /// Every member, sorted.
    public var pids: [Int32]
    /// The root process's start.
    public var startTime: Date
    /// The root's owner.
    public var userID: UInt32

    /// Sum of the members' footprints, using resident size where the footprint is unreadable.
    public var memoryBytes: UInt64
    /// `true` when some member's memory is only a lower bound (resident size) or unknown.
    public var memoryIsLowerBound: Bool
    /// Sum of the members' CPU use; 100 means one full core. `nil` when no member's is known.
    public var cpuPercent: Double?

    /// The root's working directory, when it was read.
    public var workingDirectory: String?
    /// TCP ports any member listens on, sorted.
    public var listeningPorts: [UInt16]
    /// The outermost `.app` bundle, for apps.
    public var appBundlePath: String?
    public var jvmTool: JVMTool?
    public var devServerTool: DevServerTool?
    public var service: SystemService?
    /// The Claude Code session this group runs under, if any.
    public var owningSessionID: String?
    /// `true` when a Claude Code session or the Claude app started this group.
    public var isLaunchedByClaude: Bool

    public init(
        id: String,
        kind: Kind,
        name: String,
        title: String? = nil,
        rootPID: Int32,
        pids: [Int32],
        startTime: Date,
        userID: UInt32,
        memoryBytes: UInt64 = 0,
        memoryIsLowerBound: Bool = false,
        cpuPercent: Double? = nil,
        workingDirectory: String? = nil,
        listeningPorts: [UInt16] = [],
        appBundlePath: String? = nil,
        jvmTool: JVMTool? = nil,
        devServerTool: DevServerTool? = nil,
        service: SystemService? = nil,
        owningSessionID: String? = nil,
        isLaunchedByClaude: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.title = title
        self.rootPID = rootPID
        self.pids = pids
        self.startTime = startTime
        self.userID = userID
        self.memoryBytes = memoryBytes
        self.memoryIsLowerBound = memoryIsLowerBound
        self.cpuPercent = cpuPercent
        self.workingDirectory = workingDirectory
        self.listeningPorts = listeningPorts
        self.appBundlePath = appBundlePath
        self.jvmTool = jvmTool
        self.devServerTool = devServerTool
        self.service = service
        self.owningSessionID = owningSessionID
        self.isLaunchedByClaude = isLaunchedByClaude
    }

    public var processCount: Int { pids.count }
}

public enum JVMTool: String, Codable, Sendable, CaseIterable {
    case maven, mavenTest, gradle, gradleTest

    /// Tests are what the user started; they win over the build that forked them.
    var specificity: Int {
        switch self {
        case .maven, .gradle: 0
        case .mavenTest, .gradleTest: 1
        }
    }
}

public enum DevServerTool: String, Codable, Sendable, CaseIterable {
    case next, vite, webpack
}

/// macOS services that commonly explain a slow Mac. The interface supplies the explanation.
public enum SystemService: String, Codable, Sendable, CaseIterable {
    /// `kernel_task`: the kernel, which also throttles the CPU when the Mac is hot.
    case kernel
    case windowServer
    /// Spotlight indexing: `mds`, `mds_stores`, `mdworker`.
    case spotlight
    /// The Storage pane of System Settings measuring app and file sizes.
    case storageScan
    case camera
    case audio
    case timeMachine
}
