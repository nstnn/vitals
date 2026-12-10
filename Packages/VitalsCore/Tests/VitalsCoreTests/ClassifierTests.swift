import Foundation
import Testing
@testable import VitalsCore

/// Classifies a hand-made process tree that covers every rule. The fixture uses made-up paths
/// under `/Users/dev`, shaped like the processes seen on a real Mac.
@Suite struct ClassifierFixtureTests {
    let snapshot: Snapshot
    let classification: Classification

    init() throws {
        let url = try #require(Bundle.module.url(
            forResource: "classifier-processes", withExtension: "json", subdirectory: "Fixtures"))
        snapshot = try Snapshot.jsonDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        classification = Classifier.classify(snapshot)
    }

    private func group(_ pid: Int32) throws -> ProcessGroup {
        try #require(classification.group(containing: pid))
    }

    @Test func everyProcessBelongsToExactlyOneGroup() {
        let grouped = classification.groups.flatMap(\.pids)
        #expect(grouped.count == snapshot.processes.count)
        #expect(Set(grouped) == Set(snapshot.processes.map(\.pid)))
        #expect(Set(classification.groups.map(\.id)).count == classification.groups.count)
    }

    @Test func groupsAreSortedByMemory() {
        let memory = classification.groups.map(\.memoryBytes)
        #expect(memory == memory.sorted(by: >))
        #expect(classification.groups.first?.kind == .nextBuild)
    }

    @Test func desktopSessionKeepsItsWrapperToolsAndShellsButNotItsBuild() throws {
        let session = try group(1011)
        #expect(session.kind == .claudeSession)
        #expect(session.name == "shop")
        #expect(session.rootPID == 1011)
        #expect(session.pids == [1010, 1011, 1012, 1013, 1014, 1015])
        #expect(session.isLaunchedByClaude)
        #expect(session.owningSessionID == nil)

        let build = try group(1016)
        #expect(build.kind == .nextBuild)
        #expect(build.name == "shop")
        #expect(build.pids == [1016, 1017])
        #expect(build.owningSessionID == session.id)
        #expect(build.isLaunchedByClaude)
        #expect(build.memoryBytes == UInt64(4.8 * Double(1 << 30)) + UInt64(1.7 * Double(1 << 30)))
        #expect(build.cpuPercent == 270)
        #expect(!build.memoryIsLowerBound)
    }

    @Test func devServerCollectsItsPortAndOwner() throws {
        let session = try group(1021)
        #expect(session.kind == .claudeSession)
        #expect(session.name == "blog")
        #expect(session.pids == [1020, 1021, 1022])

        let server = try group(1024)
        #expect(server.kind == .devServer)
        #expect(server.devServerTool == .next)
        #expect(server.rootPID == 1023)
        #expect(server.pids == [1023, 1024])
        #expect(server.listeningPorts == [3030])
        #expect(server.owningSessionID == session.id)
    }

    @Test func terminalSessionAndItsMavenTests() throws {
        let session = try group(1103)
        #expect(session.kind == .claudeSession)
        #expect(session.name == "api")
        #expect(session.pids == [1103, 1104])
        #expect(!session.isLaunchedByClaude)

        let maven = try group(1106)
        #expect(maven.kind == .jvmBuild)
        #expect(maven.jvmTool == .mavenTest)
        #expect(maven.rootPID == 1105)
        #expect(maven.pids == [1105, 1106])
        #expect(maven.owningSessionID == session.id)
        #expect(maven.isLaunchedByClaude)
    }

    @Test func shellCommandIsItsOwnGroupNotPartOfTheTerminal() throws {
        let python = try group(1114)
        #expect(python.kind == .other)
        #expect(python.name == "Python")
        #expect(python.pids == [1113, 1114])
        #expect(python.appBundlePath == nil)

        let terminal = try group(1100)
        #expect(terminal.kind == .app)
        #expect(terminal.name == "Terminal")
        #expect(terminal.pids == [1100, 1101, 1102, 1111, 1112])
        #expect(terminal.memoryIsLowerBound) // login runs as root
    }

    @Test func appsCollectHelpersIncludingOnesLaunchdStarted() throws {
        let claude = try group(1000)
        #expect(claude.kind == .app)
        #expect(claude.id == "app:/Applications/Claude.app")
        #expect(claude.name == "Claude")
        #expect(claude.rootPID == 1000)
        #expect(claude.pids == [1000, 1001, 1002])

        let brave = try group(1201)
        #expect(brave.name == "Brave Browser")
        // The Claude in Chrome native host is not a session.
        #expect(brave.pids == [1200, 1201, 1202])
    }

    @Test func systemServicesMergeByService() throws {
        let spotlight = try group(534)
        #expect(spotlight.kind == .systemService)
        #expect(spotlight.service == .spotlight)
        #expect(spotlight.id == "service:spotlight")
        #expect(spotlight.pids == [363, 534, 600])
        #expect(spotlight.cpuPercent == 47)
        #expect(spotlight.memoryIsLowerBound)

        #expect(try group(701).service == .storageScan)
        #expect(try group(701).pids == [700, 701])
        #expect(try group(0).service == .kernel)
        #expect(try group(407).service == .windowServer)
        #expect(try group(545).service == .camera)
        #expect(try group(0).cpuPercent == nil)
    }

    @Test func everythingElseFallsThroughToItsTree() throws {
        #expect(try group(1).pids == [1])
        #expect(try group(1).kind == .other)
        #expect(try group(1301).pids == [1300, 1301])
        // A user's own executable named like a system service is not that service.
        #expect(try group(710).kind == .other)
    }

    @Test func reusedParentPIDDoesNotAdoptAnOlderProcess() throws {
        let vite = try group(1400)
        #expect(vite.kind == .devServer)
        #expect(vite.devServerTool == .vite)
        #expect(vite.pids == [1400])
        #expect(vite.owningSessionID == nil)
        #expect(!vite.isLaunchedByClaude)
        #expect(try group(1500).pids == [1500])
    }

    @Test func idsStayStableAcrossScans() {
        var later = snapshot
        later.processes = later.processes.map { process in
            var process = process
            process.cpuPercent = 0
            return process
        }
        later.processes.removeAll { $0.pid == 1017 }
        let ids = Set(Classifier.classify(later).groups.map(\.id))
        #expect(ids == Set(classification.groups.map(\.id)))
    }
}

@Suite struct ProcessTreeTests {
    static let start = Date(timeIntervalSince1970: 1_765_000_000)

    static func process(_ pid: Int32, _ parent: Int32, _ name: String = "p", startOffset: Double = 0) -> ProcessSample {
        ProcessSample(pid: pid, parentPID: parent, userID: 501, command: name, startTime: start + startOffset)
    }

    @Test func walksUpAndDown() {
        let tree = ProcessTree([
            Self.process(0, 0), Self.process(1, 0), Self.process(10, 1), Self.process(11, 10),
            Self.process(12, 10), Self.process(13, 12),
        ])
        #expect(tree.ancestors(of: 13).map(\.pid) == [12, 10, 1])
        #expect(tree.descendants(of: 10).map(\.pid) == [11, 12, 13])
        #expect(tree.children(of: 10).map(\.pid) == [11, 12])
        // launchd's parent is pid 0, which is never a parent.
        #expect(tree.parent(of: 1) == nil)
        #expect(tree.descendants(of: 0).isEmpty)
    }

    @Test func survivesCyclesAndMissingParents() {
        let tree = ProcessTree([Self.process(20, 21), Self.process(21, 20), Self.process(30, 999)])
        #expect(tree.ancestors(of: 20).map(\.pid) == [21])
        #expect(tree.descendants(of: 20).map(\.pid) == [21])
        #expect(tree.parent(of: 30) == nil)
    }
}

@Suite struct ClassifierRuleTests {
    static func process(
        _ name: String, path: String? = nil, arguments: [String]? = nil
    ) -> ProcessSample {
        ProcessSample(
            pid: 100, parentPID: 1, userID: 501, command: name,
            executablePath: path ?? "/opt/homebrew/bin/\(name)",
            startTime: Date(timeIntervalSince1970: 0), arguments: arguments)
    }

    @Test func claudeCodeShapes() {
        #expect(ClaudeCodeRule.isSession(Self.process("claude", arguments: ["claude"])))
        // Arguments are unreadable for some processes; the executable alone decides then.
        #expect(ClaudeCodeRule.isSession(Self.process("claude")))
        #expect(ClaudeCodeRule.isSession(Self.process("node", arguments: [
            "node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js",
        ])))
        #expect(!ClaudeCodeRule.isSession(Self.process("claude", arguments: ["claude", "mcp", "serve"])))
        #expect(!ClaudeCodeRule.isSession(Self.process("claude", arguments: ["claude", "--chrome-native-host"])))
        #expect(!ClaudeCodeRule.isSession(Self.process("node", arguments: ["node", "server.js"])))
        #expect(!ClaudeCodeRule.isSession(Self.process("Claude", path: "/Applications/Claude.app/Contents/MacOS/Claude")))
    }

    @Test func nodeTools() {
        func node(_ arguments: String...) -> ProcessSample { Self.process("node", arguments: arguments) }
        #expect(NodeRules.isNextBuild(node("node", "/x/node_modules/.bin/next", "build")))
        #expect(NodeRules.isNextBuild(node("node", "--max-old-space-size=8192", "/x/next/dist/bin/next.js", "build")))
        #expect(!NodeRules.isNextBuild(node("node", "/x/node_modules/.bin/next", "dev")))
        #expect(NodeRules.devServer(node("node", "/x/node_modules/.bin/next", "start")) == .next)
        #expect(NodeRules.devServer(node("node", "/x/node_modules/vite/bin/vite.js", "--port", "5173")) == .vite)
        #expect(NodeRules.devServer(node("node", "/x/node_modules/.bin/vite", "build")) == nil)
        #expect(NodeRules.devServer(node("node", "/x/node_modules/.bin/webpack", "serve")) == .webpack)
        #expect(NodeRules.devServer(node("node", "/x/webpack-dev-server.js")) == .webpack)
        // A file argument named like a tool is not the tool.
        #expect(NodeRules.devServer(node("node", "a.js", "b.js", "c.js", "d.js", "vite")) == nil)
        // Only runtimes count; a Python script called next is not Next.js.
        #expect(!NodeRules.isNextBuild(Self.process("python3", arguments: ["python3", "next", "build"])))
    }

    @Test func jvmTools() {
        func java(_ arguments: String...) -> ProcessSample { Self.process("java", arguments: arguments) }
        #expect(JVMRule.tool(java("java", "-cp", "/x/gradle-launcher.jar", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "8.10")) == .gradle)
        #expect(JVMRule.tool(java("java", "worker.org.gradle.process.internal.worker.GradleWorkerMain", "'Gradle Test Executor 1'")) == .gradleTest)
        #expect(JVMRule.tool(java("java", "-cp", "/Users/dev/.m2/repository/x.jar", "Main")) == .maven)
        #expect(JVMRule.tool(java("java", "-jar", "/x/jdtls/plugins/launcher.jar")) == nil)
        #expect(JVMRule.tool(Self.process("java")) == nil)
    }

    @Test func classifyingOptionsReadOnlyCandidates() {
        let options = Sampler.Options.classifying(userID: 501)
        #expect(options.readsCommandLine(Self.process("node")))
        #expect(options.readsCommandLine(Self.process("java")))
        #expect(options.readsCommandLine(Self.process("2.1.0", path: "/Users/dev/.local/share/claude/versions/2.1.0")))
        #expect(!options.readsCommandLine(Self.process("Finder")))
        #expect(options.readsListeningPorts(Self.process("node")))
        #expect(!options.readsListeningPorts(Self.process("java")))

        var other = Self.process("node")
        other.userID = 0
        #expect(!options.readsCommandLine(other))
    }
}
