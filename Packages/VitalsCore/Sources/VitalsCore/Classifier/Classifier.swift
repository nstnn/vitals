import Darwin
import Foundation

/// The groups of one process scan.
public struct Classification: Sendable, Hashable {
    /// Largest memory first.
    public let groups: [ProcessGroup]
    private let groupIndexByPID: [Int32: Int]

    init(groups: [ProcessGroup]) {
        self.groups = groups
        var index: [Int32: Int] = [:]
        for (position, group) in groups.enumerated() {
            for pid in group.pids { index[pid] = position }
        }
        groupIndexByPID = index
    }

    public func group(containing pid: Int32) -> ProcessGroup? {
        groupIndexByPID[pid].map { groups[$0] }
    }

    public func group(id: String) -> ProcessGroup? {
        groups.first { $0.id == id }
    }
}

/// Sorts every process of a scan into exactly one ``ProcessGroup``. A pure function of the
/// processes, so recorded snapshots test it.
///
/// Each process walks up its ancestors:
/// 1. The nearest process a specific rule matches anchors its group. Rules, first match wins:
///    Claude Code session, Next.js build, dev server, Maven or Gradle JVM, known system service.
///    A match nested inside a match of the same kind joins the outer one, so a build's workers
///    and a session's sub-sessions stay one group. A build or server inside a session is its
///    own group that records the session as its owner.
/// 2. Otherwise, a command started from a shell (`zsh` → `python …`) is its own group, with
///    everything it starts. The outermost such command wins.
/// 3. Otherwise, the outermost ancestor inside an `.app` bundle names the app, and the process
///    joins that app's group with all the app's helpers.
/// 4. Otherwise, the process joins the tree of its outermost ancestor below `launchd`.
public enum Classifier {
    public static func classify(_ snapshot: Snapshot) -> Classification {
        classify(snapshot.processes)
    }

    public static func classify(_ processes: [ProcessSample]) -> Classification {
        let tree = ProcessTree(processes)
        var anchors: [Int32: Anchor] = [:]
        for process in tree.processes.values {
            if let anchor = anchor(for: process) { anchors[process.pid] = anchor }
        }

        /// The outermost anchor of the same kind that encloses `pid` without a different kind between.
        func effectiveAnchor(_ pid: Int32) -> Int32 {
            guard let kind = anchors[pid]?.kind else { return pid }
            var current = pid
            for ancestor in tree.ancestors(of: pid) {
                guard let above = anchors[ancestor.pid] else { continue }
                guard above.kind == kind else { break }
                current = ancestor.pid
            }
            return current
        }

        var members: [Key: [ProcessSample]] = [:]
        for process in tree.processes.values {
            members[key(for: process, tree: tree, anchors: anchors, effectiveAnchor: effectiveAnchor), default: []]
                .append(process)
        }

        func sessionID(above pid: Int32) -> String? {
            tree.ancestors(of: pid)
                .first { anchors[$0.pid] == .claudeSession }
                .flatMap { tree[effectiveAnchor($0.pid)] }
                .map { anchoredID(.claudeSession, $0) }
        }

        let groups = members.map { key, processes in
            makeGroup(key: key, members: processes, tree: tree, anchors: anchors, sessionID: sessionID)
        }
        return Classification(groups: groups.sorted {
            ($0.memoryBytes, $1.id) > ($1.memoryBytes, $0.id)
        })
    }

    /// Whether the classifier uses this process's arguments and working directory.
    public static func needsCommandLine(_ process: ProcessSample) -> Bool {
        ClaudeCodeRule.needsCommandLine(process)
            || NodeRules.runtimes.contains(process.name)
            || JVMRule.isJava(process)
    }

    /// Whether the classifier uses this process's listening ports.
    public static func needsListeningPorts(_ process: ProcessSample) -> Bool {
        NodeRules.mayListen(process)
    }

    // MARK: - Rules

    enum Anchor: Hashable {
        case claudeSession
        case nextBuild
        case devServer(DevServerTool)
        case jvm(JVMTool)
        case service(SystemService)

        var kind: ProcessGroup.Kind {
            switch self {
            case .claudeSession: .claudeSession
            case .nextBuild: .nextBuild
            case .devServer: .devServer
            case .jvm: .jvmBuild
            case .service: .systemService
            }
        }
    }

    static func anchor(for process: ProcessSample) -> Anchor? {
        if ClaudeCodeRule.isSession(process) { return .claudeSession }
        if NodeRules.isNextBuild(process) { return .nextBuild }
        if let tool = NodeRules.devServer(process) { return .devServer(tool) }
        if let tool = JVMRule.tool(process) { return .jvm(tool) }
        if let service = SystemServiceRule.service(process) { return .service(service) }
        return nil
    }

    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh", "nu"]

    static func isShell(_ process: ProcessSample) -> Bool {
        shells.contains(process.name.hasPrefix("-") ? String(process.name.dropFirst()) : process.name)
    }

    // MARK: - Assignment

    private enum Key: Hashable {
        case anchored(Int32)
        case service(SystemService)
        case app(String)
        case command(Int32)
        case other(Int32)
    }

    private static func key(
        for process: ProcessSample,
        tree: ProcessTree,
        anchors: [Int32: Anchor],
        effectiveAnchor: (Int32) -> Int32
    ) -> Key {
        if ClaudeCodeRule.isSessionWrapper(process),
           let session = tree.children(of: process.pid).first(where: { anchors[$0.pid] == .claudeSession }) {
            return .anchored(effectiveAnchor(session.pid))
        }

        let chain = [process] + tree.ancestors(of: process.pid)
        if let anchored = chain.first(where: { anchors[$0.pid] != nil }) {
            let pid = effectiveAnchor(anchored.pid)
            if case .service(let service) = anchors[pid] { return .service(service) }
            return .anchored(pid)
        }
        let command = chain.last { candidate in
            !isShell(candidate) && tree.parent(of: candidate.pid).map(isShell) == true
        }
        if let command { return .command(command.pid) }
        if let bundled = chain.last(where: { $0.appBundlePath != nil }), let path = bundled.appBundlePath {
            return .app(path)
        }
        return .other(chain.last { $0.pid > 1 }?.pid ?? process.pid)
    }

    // MARK: - Groups

    private static func makeGroup(
        key: Key,
        members: [ProcessSample],
        tree: ProcessTree,
        anchors: [Int32: Anchor],
        sessionID: (Int32) -> String?
    ) -> ProcessGroup {
        let pids = Set(members.map(\.pid))
        let earliest = members.min { ($0.startTime, $0.pid) < ($1.startTime, $1.pid) }!

        let root: ProcessSample
        let kind: ProcessGroup.Kind
        let id: String
        switch key {
        case .anchored(let pid):
            root = tree[pid]!
            kind = anchors[pid]!.kind
            id = anchoredID(kind, root)
        case .service(let service):
            root = earliest
            kind = .systemService
            id = "service:\(service.rawValue)"
        case .app(let path):
            let tops = members.filter { tree.parent(of: $0.pid).map { !pids.contains($0.pid) } ?? true }
            root = tops.first { $0.executablePath?.hasPrefix(path + "/Contents/MacOS/") == true }
                ?? tops.min { ($0.startTime, $0.pid) < ($1.startTime, $1.pid) }
                ?? earliest
            kind = .app
            id = "app:\(path)"
        case .command(let pid), .other(let pid):
            root = tree[pid]!
            kind = .other
            id = anchoredID(.other, root)
        }

        var group = ProcessGroup(
            id: id,
            kind: kind,
            name: root.name,
            rootPID: root.pid,
            pids: pids.sorted(),
            startTime: root.startTime,
            userID: root.userID,
            memoryBytes: members.reduce(0) { $0 + ($1.memoryBytes ?? 0) },
            memoryIsLowerBound: members.contains { $0.footprintBytes == nil },
            workingDirectory: root.workingDirectory,
            listeningPorts: Set(members.flatMap { $0.listeningPorts ?? [] }).sorted()
        )
        let cpu = members.compactMap(\.cpuPercent)
        group.cpuPercent = cpu.isEmpty ? nil : cpu.reduce(0, +)

        switch key {
        case .anchored:
            if let folder = root.workingDirectory.flatMap(folderName) { group.name = folder }
            if kind == .claudeSession { group.title = root.sessionTitle }
            let memberAnchors = members.compactMap { anchors[$0.pid] }
            group.jvmTool = memberAnchors.compactMap { anchor -> JVMTool? in
                if case .jvm(let tool) = anchor { tool } else { nil }
            }.max { $0.specificity < $1.specificity }
            if case .devServer(let tool) = anchors[root.pid] { group.devServerTool = tool }
        case .service(let service):
            group.service = service
        case .app(let path):
            group.appBundlePath = path
            group.name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        case .command, .other:
            break
        }

        if kind != .claudeSession {
            group.owningSessionID = sessionID(root.pid)
        }
        group.isLaunchedByClaude = group.owningSessionID != nil
            || tree.ancestors(of: root.pid).contains { $0.appBundlePath?.hasSuffix("/Claude.app") == true }
        return group
    }

    private static func anchoredID(_ kind: ProcessGroup.Kind, _ root: ProcessSample) -> String {
        let started = Int64((root.startTime.timeIntervalSince1970 * 1000).rounded())
        return "\(kind.rawValue):\(root.pid)@\(started)"
    }

    private static func folderName(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }
}

extension Sampler.Options {
    /// Reads what ``Classifier`` uses: the command lines, listening ports and session names of the
    /// user's own candidate processes. Other users' processes are unreadable anyway.
    public static func classifying(userID: UInt32 = getuid()) -> Sampler.Options {
        Sampler.Options(
            readsCommandLine: { $0.userID == userID && Classifier.needsCommandLine($0) },
            readsListeningPorts: { $0.userID == userID && Classifier.needsListeningPorts($0) },
            sessionTitle: { process in
                guard process.userID == userID, ClaudeCodeRule.isSession(process) else { return nil }
                return ClaudeSessionCollector().title(pid: process.pid, startTime: process.startTime)
            }
        )
    }
}
