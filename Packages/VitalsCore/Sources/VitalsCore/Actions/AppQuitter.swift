import AppKit

/// Quits an app as Command-Q does (`NSRunningApplication.terminate()`), or force-quits it when
/// the user confirmed that separately.
///
/// Only the app's own instances are asked: running applications at the group's bundle path whose
/// pid still names a process of the group. Helpers exit with their app.
@MainActor
public struct AppQuitter {
    public struct Result: Sendable, Hashable {
        /// App instances that were asked to quit.
        public var requested: [Int32] = []
        /// Requested instances still running when the wait ended.
        public var survivors: [Int32] = []
        /// Instances that refused the request.
        public var refused: [Int32] = []

        public init() {}
    }

    public var context: ActionContext
    /// How long the app gets to quit. It may be waiting for the user to save changes.
    public var gracePeriod: Duration
    public var pollInterval: Duration

    public init(context: ActionContext = .current, gracePeriod: Duration = .seconds(5), pollInterval: Duration = .milliseconds(100)) {
        self.context = context
        self.gracePeriod = gracePeriod
        self.pollInterval = pollInterval
    }

    public func quit(_ group: ProcessGroup, processes: [ProcessSample], force: Bool = false) async -> Result {
        var result = Result()
        guard let bundle = group.appBundlePath else { return result }
        let members = Dictionary(
            processes.filter { group.pids.contains($0.pid) }.map { ($0.pid, $0) },
            uniquingKeysWith: { first, _ in first })

        var requested: [ProcessSample] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let process = members[app.processIdentifier],
                  app.bundleURL?.standardizedFileURL.path == bundle || process.pid == group.rootPID,
                  ActionPolicy.maySignal(process, context: context),
                  ProcessIdentity.isRunning(process)
            else { continue }
            if force ? app.forceTerminate() : app.terminate() {
                requested.append(process)
            } else {
                result.refused.append(process.pid)
            }
        }
        result.requested = requested.map(\.pid)
        result.survivors = await ProcessTerminator.waitForExit(requested, gracePeriod: gracePeriod, pollInterval: pollInterval)
            .map(\.pid)
        return result
    }
}
