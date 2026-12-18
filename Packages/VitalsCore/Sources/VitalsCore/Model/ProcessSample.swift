import Foundation

/// One process at the time of a snapshot.
///
/// macOS lets an unprivileged app read full statistics only for the user's own processes.
/// For processes owned by root or by system users (`WindowServer`, `mds_stores`, …)
/// `footprintBytes` and `cpuTimeSeconds` stay `nil`; `residentBytes` and `cpuPercent` then come
/// from `ps`, which runs with elevated rights. `kernel_task` has no statistics at all.
public struct ProcessSample: Codable, Sendable, Hashable, Identifiable {
    public var pid: Int32
    public var parentPID: Int32
    /// Effective user ID.
    public var userID: UInt32
    /// The kernel's short process name, at most 16 characters.
    public var command: String
    /// `nil` for `kernel_task` and for processes that exited during the scan.
    public var executablePath: String?
    public var startTime: Date

    /// Physical footprint: Activity Monitor's "Memory" column. Own processes only.
    public var footprintBytes: UInt64?
    /// Resident set size, readable for more processes than the footprint. It misses memory mapped
    /// for the GPU, so it can be far lower: `WindowServer` shows a fraction of its footprint.
    public var residentBytes: UInt64?
    /// User plus system CPU time since the process started. Own processes only.
    public var cpuTimeSeconds: Double?
    /// CPU use since the previous snapshot; 100 means one full core. For processes without
    /// `cpuTimeSeconds` this is `ps`'s decaying average instead.
    public var cpuPercent: Double?

    /// Read only for selected processes; `nil` when not requested or not readable.
    public var arguments: [String]?
    public var workingDirectory: String?
    /// TCP ports the process listens on, sorted. Empty when it listens on none.
    public var listeningPorts: [UInt16]?
    /// The name of the Claude Code session this process runs; see ``ClaudeSessionCollector``.
    public var sessionTitle: String?

    public init(
        pid: Int32,
        parentPID: Int32,
        userID: UInt32,
        command: String,
        executablePath: String? = nil,
        startTime: Date,
        footprintBytes: UInt64? = nil,
        residentBytes: UInt64? = nil,
        cpuTimeSeconds: Double? = nil,
        cpuPercent: Double? = nil,
        arguments: [String]? = nil,
        workingDirectory: String? = nil,
        listeningPorts: [UInt16]? = nil,
        sessionTitle: String? = nil
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.userID = userID
        self.command = command
        self.executablePath = executablePath
        self.startTime = startTime
        self.footprintBytes = footprintBytes
        self.residentBytes = residentBytes
        self.cpuTimeSeconds = cpuTimeSeconds
        self.cpuPercent = cpuPercent
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.listeningPorts = listeningPorts
        self.sessionTitle = sessionTitle
    }

    public var id: Int32 { pid }

    /// The executable's file name, or the kernel's short name when the path is unknown.
    public var name: String {
        guard let executablePath, !executablePath.isEmpty else { return command }
        guard let slash = executablePath.utf8.lastIndex(of: UInt8(ascii: "/")) else { return executablePath }
        return String(executablePath[executablePath.utf8.index(after: slash)...])
    }

    /// The best available memory figure: the footprint, else the resident size as a lower bound.
    public var memoryBytes: UInt64? { footprintBytes ?? residentBytes }

    /// The outermost `.app` bundle containing the executable, such as
    /// `/Applications/Brave Browser.app` for one of its helpers.
    public var appBundlePath: String? {
        guard let executablePath, let start = executablePath.firstIndex(ofASCII: ".app/") else { return nil }
        return String(executablePath[..<start]) + ".app"
    }
}

extension String {
    /// Where `text`, which must be ASCII, first occurs. Compares bytes: `range(of:)` and
    /// `contains(_:)` compare Unicode characters, and over every path of every scan that took about
    /// half of the classifier's time.
    func firstIndex(ofASCII text: StaticString) -> String.Index? {
        var path = self
        let offset = path.withUTF8 { bytes -> Int? in
            guard let base = bytes.baseAddress,
                  let found = memmem(base, bytes.count, text.utf8Start, text.utf8CodeUnitCount) else { return nil }
            return UnsafeRawPointer(found) - UnsafeRawPointer(base)
        }
        return offset.map { utf8.index(utf8.startIndex, offsetBy: $0) }
    }
}
