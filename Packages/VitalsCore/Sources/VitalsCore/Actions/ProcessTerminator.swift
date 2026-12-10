import Darwin
import Foundation

/// Stops a group's processes with signals, children first.
///
/// Before each signal it checks that the pid still names the process the snapshot saw (same
/// start time and owner), so a pid reused since the scan is never hit. ``ActionPolicy`` is
/// checked again for every process.
public struct ProcessTerminator: Sendable {
    public struct Result: Sendable, Hashable {
        /// Processes that were sent the signal.
        public var signaled: [Int32] = []
        /// Signaled processes still running when the wait ended.
        public var survivors: [Int32] = []
        /// Processes that had exited, or whose pid now names another process.
        public var gone: [Int32] = []
        /// Processes Vitals may not signal, or for which macOS refused the signal.
        public var refused: [Int32] = []

        public init() {}
    }

    public var context: ActionContext
    /// How long processes get to exit before they count as survivors.
    public var gracePeriod: Duration
    public var pollInterval: Duration

    public init(context: ActionContext = .current, gracePeriod: Duration = .seconds(5), pollInterval: Duration = .milliseconds(100)) {
        self.context = context
        self.gracePeriod = gracePeriod
        self.pollInterval = pollInterval
    }

    /// Sends `SIGTERM`, or `SIGKILL` when `force` is set, to `processes`, deepest first, then waits
    /// up to the grace period for them to exit.
    public func stop(_ processes: [ProcessSample], force: Bool = false) async -> Result {
        var result = Result()
        var signaled: [ProcessSample] = []
        for process in Self.childrenFirst(processes) {
            guard ActionPolicy.maySignal(process, context: context) else {
                result.refused.append(process.pid)
                continue
            }
            guard ProcessIdentity.isRunning(process) else {
                result.gone.append(process.pid)
                continue
            }
            if kill(process.pid, force ? SIGKILL : SIGTERM) == 0 {
                signaled.append(process)
            } else if errno == ESRCH {
                result.gone.append(process.pid)
            } else {
                result.refused.append(process.pid)
            }
        }
        result.signaled = signaled.map(\.pid)
        result.survivors = await Self.waitForExit(signaled, gracePeriod: gracePeriod, pollInterval: pollInterval)
            .map(\.pid)
        return result
    }

    /// The processes still running once all have exited or the grace period has passed.
    static func waitForExit(_ processes: [ProcessSample], gracePeriod: Duration, pollInterval: Duration) async -> [ProcessSample] {
        let deadline = ContinuousClock.now + gracePeriod
        var running = processes
        while true {
            running = running.filter(ProcessIdentity.isRunning)
            if running.isEmpty || ContinuousClock.now >= deadline || Task.isCancelled { return running }
            try? await Task.sleep(for: pollInterval)
        }
    }

    /// Deepest processes first, so a parent cannot restart a child that has just exited.
    static func childrenFirst(_ processes: [ProcessSample]) -> [ProcessSample] {
        let tree = ProcessTree(processes)
        let depth = Dictionary(processes.map { ($0.pid, tree.ancestors(of: $0.pid).count) }, uniquingKeysWith: max)
        return processes.sorted { (depth[$0.pid] ?? 0, $0.pid) > (depth[$1.pid] ?? 0, $1.pid) }
    }
}
