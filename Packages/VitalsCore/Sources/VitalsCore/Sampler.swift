import Dispatch
import Foundation

/// Takes snapshots. Remembers what rates need between calls: the previous CPU ticks and each
/// process's CPU time. Also caches command lines, which rarely change and cost more to read.
public actor Sampler {
    public struct Options: Sendable {
        /// Scan processes. Without it a snapshot holds only the global metrics.
        public var includesProcesses: Bool
        /// Fill in CPU and resident memory through `ps` for processes the APIs cannot read.
        public var usesProcessStatusTool: Bool
        /// Processes whose arguments and working directory are read. Cached per process.
        public var readsCommandLine: @Sendable (ProcessSample) -> Bool
        /// Processes whose listening ports are read, again on every scan.
        public var readsListeningPorts: @Sendable (ProcessSample) -> Bool
        /// The name of the Claude Code session a process runs. Asked on every scan, because the user
        /// can rename a session, and only for processes whose command line is read.
        public var sessionTitle: @Sendable (ProcessSample) -> String?
        /// How long a disk reading is reused. Reading the disk costs more than everything else.
        public var diskInterval: Duration

        public init(
            includesProcesses: Bool = true,
            usesProcessStatusTool: Bool = true,
            readsCommandLine: @escaping @Sendable (ProcessSample) -> Bool = { _ in false },
            readsListeningPorts: @escaping @Sendable (ProcessSample) -> Bool = { _ in false },
            sessionTitle: @escaping @Sendable (ProcessSample) -> String? = { _ in nil },
            diskInterval: Duration = .seconds(60)
        ) {
            self.includesProcesses = includesProcesses
            self.usesProcessStatusTool = usesProcessStatusTool
            self.readsCommandLine = readsCommandLine
            self.readsListeningPorts = readsListeningPorts
            self.sessionTitle = sessionTitle
            self.diskInterval = diskInterval
        }
    }

    public var options: Options

    private var previousTicks: CPUTicks?
    private var previousScanUptime: UInt64?
    private var previousCPUTimes: [ProcessKey: Double] = [:]
    private var commandLines: [CommandLineKey: CommandLine] = [:]
    private var lastProcesses: [ProcessSample] = []
    private var lastDisk: (metrics: DiskMetrics?, time: ContinuousClock.Instant)?
    private var processCollector = ProcessCollector()
    private var commandLineCollector = CommandLineCollector()

    public init(options: Options = Options()) {
        self.options = options
    }

    public func setOptions(_ options: Options) {
        self.options = options
    }

    /// Takes a snapshot. With `scanningProcesses` false it reuses the previous process scan, so
    /// cheap global metrics can be sampled more often than the process list.
    public func sample(scanningProcesses: Bool = true) -> Snapshot {
        let ticks = CPUCollector.ticks()
        let cpu = CPUCollector.metrics(
            previous: previousTicks,
            current: ticks,
            logicalCores: CPUCollector.logicalCores,
            loadAverage: CPUCollector.loadAverage()
        )
        if let ticks { previousTicks = ticks }

        if !options.includesProcesses {
            lastProcesses = []
        } else if scanningProcesses || lastProcesses.isEmpty {
            lastProcesses = scanProcesses()
        }

        return Snapshot(
            date: Date(),
            memory: MemoryCollector.read(),
            cpu: cpu,
            disk: disk(),
            thermal: ThermalCollector.read(),
            battery: BatteryCollector.read(),
            processes: lastProcesses
        )
    }

    private func disk() -> DiskMetrics? {
        let now = ContinuousClock.now
        if let lastDisk, lastDisk.time.duration(to: now) < options.diskInterval {
            return lastDisk.metrics
        }
        let metrics = DiskCollector.read()
        lastDisk = (metrics, now)
        return metrics
    }

    private func scanProcesses() -> [ProcessSample] {
        var processes = processCollector.scan()
        let uptime = DispatchTime.now().uptimeNanoseconds
        let elapsed = previousScanUptime.map { Double(uptime &- $0) / 1_000_000_000 }
        let fallback = options.usesProcessStatusTool && processes.contains { $0.cpuTimeSeconds == nil }
            ? ProcessStatusTool.read()
            : [:]

        var cpuTimes: [ProcessKey: Double] = [:]
        var liveCommandLines: [CommandLineKey: CommandLine] = [:]
        for index in processes.indices {
            var process = processes[index]
            let key = ProcessKey(pid: process.pid, startTime: process.startTime)

            if let seconds = process.cpuTimeSeconds {
                cpuTimes[key] = seconds
                if let elapsed, let previous = previousCPUTimes[key] {
                    process.cpuPercent = Self.cpuPercent(from: previous, to: seconds, elapsed: elapsed)
                }
            } else if let entry = fallback[process.pid] {
                process.cpuPercent = entry.cpuPercent
                process.residentBytes = entry.residentBytes
            }

            if options.readsCommandLine(process) {
                // The path is part of the key because exec keeps the pid and start time.
                let commandKey = CommandLineKey(process: key, executablePath: process.executablePath)
                let commandLine = commandLines[commandKey] ?? CommandLine(
                    arguments: commandLineCollector.arguments(pid: process.pid),
                    workingDirectory: CommandLineCollector.workingDirectory(pid: process.pid)
                )
                liveCommandLines[commandKey] = commandLine
                process.arguments = commandLine.arguments
                process.workingDirectory = commandLine.workingDirectory
                process.sessionTitle = options.sessionTitle(process)
            }
            if options.readsListeningPorts(process) {
                process.listeningPorts = PortCollector.listeningTCPPorts(pid: process.pid)
            }
            processes[index] = process
        }

        previousScanUptime = uptime
        previousCPUTimes = cpuTimes
        commandLines = liveCommandLines
        return processes
    }

    /// CPU use between two readings of a process's CPU time; 100 means one full core.
    /// `nil` when the interval is empty or the time went backwards, as it can across `exec`.
    static func cpuPercent(from previous: Double, to current: Double, elapsed: Double) -> Double? {
        guard elapsed > 0, current >= previous else { return nil }
        return (current - previous) / elapsed * 100
    }
}

/// Identifies one process instance: a pid can be reused once its process exits.
private struct ProcessKey: Hashable {
    var pid: Int32
    var startTime: Date
}

private struct CommandLineKey: Hashable {
    var process: ProcessKey
    var executablePath: String?
}

private struct CommandLine {
    var arguments: [String]?
    var workingDirectory: String?
}
