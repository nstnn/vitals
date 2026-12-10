import Darwin
import Foundation

/// What Vitals offers to do about a group. The user confirms every action first.
public enum GroupAction: String, Codable, Sendable, Hashable {
    /// Ask every process of the group to exit (`SIGTERM`), children first.
    case stop
    /// Ask the app to quit, as Command-Q does. The app may ask to save changes first.
    case quit
}

/// Who Vitals is, so it never acts on itself or on another user's processes.
public struct ActionContext: Sendable, Hashable {
    public var userID: UInt32
    public var ownPID: Int32
    /// Vitals' own app bundle; `nil` when it does not run from one, as in tests.
    public var ownBundlePath: String?

    public init(userID: UInt32, ownPID: Int32, ownBundlePath: String? = nil) {
        self.userID = userID
        self.ownPID = ownPID
        self.ownBundlePath = ownBundlePath
    }

    /// This process.
    public static let current: ActionContext = {
        let path = Bundle.main.bundlePath
        return ActionContext(userID: getuid(), ownPID: getpid(), ownBundlePath: path.hasSuffix(".app") ? path : nil)
    }()
}

/// Which groups get an action, and which processes Vitals may ever signal.
///
/// Never acted on: system services, other users' and root's processes, processes below pid 100,
/// `WindowServer`, `loginwindow`, the Claude app (it hosts the Claude Code sessions), Vitals
/// itself, apps inside `/System/Library` (Finder, Dock, Control Center), and macOS agents that
/// `launchd` runs from system folders.
public enum ActionPolicy {
    /// Pids below this belong to `launchd` and early system daemons.
    public static let lowestSignalablePID: Int32 = 100
    static let protectedNames: Set<String> = ["WindowServer", "loginwindow", "launchd", "kernel_task"]

    /// The action a group's row offers, or `nil` when Vitals must leave it alone.
    /// `processes` are the snapshot's processes; only the group's root is looked up.
    public static func action(
        for group: ProcessGroup, processes: [ProcessSample], context: ActionContext = .current
    ) -> GroupAction? {
        guard let root = processes.first(where: { $0.pid == group.rootPID }) else { return nil }
        return action(for: group, root: root, context: context)
    }

    static func action(for group: ProcessGroup, root: ProcessSample, context: ActionContext) -> GroupAction? {
        guard group.kind != .systemService,
              group.userID == context.userID,
              !group.pids.contains(context.ownPID),
              maySignal(root, context: context),
              let rootPath = root.executablePath
        else { return nil }

        switch group.kind {
        case .app:
            guard let bundle = group.appBundlePath, !bundle.hasPrefix("/System/Library/") else { return nil }
            // An app whose main executable is not running, only helpers, has nothing to quit.
            return rootPath.hasPrefix(bundle + "/Contents/MacOS/") ? .quit : .stop
        case .other:
            // A macOS agent that launchd keeps running, such as one in /usr/libexec.
            if root.parentPID == 1 && isSystemExecutable(rootPath) { return nil }
            return .stop
        case .claudeSession, .nextBuild, .devServer, .jvmBuild:
            return .stop
        case .systemService:
            return nil
        }
    }

    /// Whether Vitals may send this process a signal, whatever group it is in.
    public static func maySignal(_ process: ProcessSample, context: ActionContext = .current) -> Bool {
        guard process.pid >= lowestSignalablePID,
              process.pid != context.ownPID,
              process.userID == context.userID,
              !protectedNames.contains(process.command),
              !protectedNames.contains(process.name),
              // A process without a path has exited or is the kernel.
              let path = process.executablePath
        else { return false }
        if let own = context.ownBundlePath, path.hasPrefix(own + "/") { return false }
        if path.hasSuffix("/Claude.app/Contents/MacOS/Claude") { return false }
        return true
    }

    static func isSystemExecutable(_ path: String) -> Bool {
        if path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
}
