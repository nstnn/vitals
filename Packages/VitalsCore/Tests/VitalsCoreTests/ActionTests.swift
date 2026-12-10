import Darwin
import Foundation
import Testing
@testable import VitalsCore

/// Which groups get Stop or Quit, decided on the incident fixtures (user 501).
@Suite struct ActionPolicyTests {
    static let context = ActionContext(userID: 501, ownPID: 99_999, ownBundlePath: "/Applications/Vitals.app")

    static func actions(_ fixture: String, context: ActionContext = context) throws -> [String: GroupAction?] {
        let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, fixture, "window")
        let snapshot = try #require(snapshots.last)
        let classification = Classifier.classify(snapshot)
        return Dictionary(uniqueKeysWithValues: classification.groups.map { group in
            (group.id, ActionPolicy.action(for: group, processes: snapshot.processes, context: context))
        })
    }

    @Test func appsQuitButSystemOnesAndClaudeDoNot() throws {
        let storage = try Self.actions("storage-scan-stuck")
        #expect(storage["app:/System/Applications/System Settings.app"] == .quit)
        #expect(storage["app:/System/Applications/Utilities/Terminal.app"] == .quit)
        #expect(storage["app:/System/Library/CoreServices/Finder.app"] == .some(nil))
        #expect(storage["app:/System/Library/CoreServices/loginwindow.app"] == .some(nil))
        #expect(storage["service:storageScan"] == .some(nil))
        #expect(storage["service:windowServer"] == .some(nil))
        #expect(storage["service:kernel"] == .some(nil))

        let session = try Self.actions("build-after-idle-session")
        #expect(session["app:/Applications/Claude.app"] == .some(nil), "The Claude app hosts the sessions")
    }

    @Test func sessionsBuildsServersAndJVMsStop() throws {
        let session = try Self.actions("build-after-idle-session")
        let stoppable = session.filter { $0.key.hasPrefix("claudeSession:") || $0.key.hasPrefix("nextBuild:") }
        #expect(stoppable.count == 2)
        #expect(stoppable.values.allSatisfy { $0 == .stop })

        let server = try Self.actions("bloated-dev-server")
        let kinds = server.filter { $0.key.hasPrefix("devServer:") || $0.key.hasPrefix("jvmBuild:") }
        #expect(kinds.count == 2)
        #expect(kinds.values.allSatisfy { $0 == .stop })
    }

    @Test func otherUsersGetNothing() throws {
        let stranger = ActionContext(userID: 502, ownPID: 99_999)
        let actions = try Self.actions("build-after-idle-session", context: stranger)
        #expect(actions.values.allSatisfy { $0 == nil })
    }

    @Test func vitalsNeverActsOnItself() {
        let own = ProcessSample(pid: 900, parentPID: 1, userID: 501, command: "Vitals",
                                executablePath: "/Applications/Vitals.app/Contents/MacOS/Vitals", startTime: .now)
        let app = ProcessGroup(id: "app:/Applications/Vitals.app", kind: .app, name: "Vitals", rootPID: 900,
                               pids: [900], startTime: .now, userID: 501, appBundlePath: "/Applications/Vitals.app")
        #expect(ActionPolicy.action(for: app, processes: [own], context: Self.context) == nil)
        #expect(!ActionPolicy.maySignal(own, context: Self.context))

        let byPID = ActionContext(userID: 501, ownPID: 900)
        #expect(ActionPolicy.action(for: app, processes: [own], context: byPID) == nil)
    }

    @Test func protectedProcessesAreNeverSignaled() {
        func sample(_ pid: Int32, _ command: String, _ path: String?, user: UInt32 = 501) -> ProcessSample {
            ProcessSample(pid: pid, parentPID: 1, userID: user, command: command, executablePath: path, startTime: .now)
        }
        let context = Self.context
        #expect(ActionPolicy.maySignal(sample(4000, "node", "/opt/homebrew/bin/node"), context: context))
        #expect(!ActionPolicy.maySignal(sample(99, "node", "/opt/homebrew/bin/node"), context: context))
        #expect(!ActionPolicy.maySignal(sample(4000, "node", "/opt/homebrew/bin/node", user: 0), context: context))
        #expect(!ActionPolicy.maySignal(sample(4000, "node", nil), context: context))
        #expect(!ActionPolicy.maySignal(sample(500, "loginwindow",
            "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"), context: context))
        #expect(!ActionPolicy.maySignal(sample(1000, "Claude", "/Applications/Claude.app/Contents/MacOS/Claude"), context: context))
        #expect(ActionPolicy.maySignal(sample(4000, "disclaimer", "/Applications/Claude.app/Contents/Helpers/disclaimer"), context: context))
    }

    @Test func macOSAgentsStayButShellCommandsStop() {
        let agent = ProcessSample(pid: 800, parentPID: 1, userID: 501, command: "cloudd",
                                  executablePath: "/System/Library/PrivateFrameworks/CloudKitDaemon.framework/Support/cloudd",
                                  startTime: .now)
        let shell = ProcessSample(pid: 801, parentPID: 1, userID: 501, command: "zsh", executablePath: "/bin/zsh", startTime: .now)
        let sleep = ProcessSample(pid: 802, parentPID: 801, userID: 501, command: "sleep", executablePath: "/bin/sleep", startTime: .now)
        let service = ProcessSample(pid: 803, parentPID: 1, userID: 501, command: "postgres",
                                    executablePath: "/opt/homebrew/opt/postgresql/bin/postgres", startTime: .now)
        let groups = Classifier.classify([agent, shell, sleep, service]).groups
        func action(_ root: Int32) -> GroupAction? {
            groups.first { $0.rootPID == root }.flatMap {
                ActionPolicy.action(for: $0, processes: [agent, shell, sleep, service], context: Self.context)
            }
        }
        #expect(action(800) == nil)
        #expect(action(802) == .stop)
        #expect(action(803) == .stop)
    }

    @Test func appWithoutItsMainProcessStops() {
        let helper = ProcessSample(pid: 820, parentPID: 1, userID: 501, command: "Backend",
                                   executablePath: "/Applications/Tool.app/Contents/Resources/bin/backend", startTime: .now)
        let group = Classifier.classify([helper]).groups[0]
        #expect(group.kind == .app)
        #expect(ActionPolicy.action(for: group, processes: [helper], context: Self.context) == .stop)
    }

    @Test func overviewRowsCarryTheirAction() throws {
        let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, "storage-scan-stuck", "window")
        let window = DiagnosisWindow(snapshots)
        let overview = Overview(
            snapshot: try #require(window.latest), classification: try #require(window.classification),
            diagnosis: Diagnostician.diagnose(window), context: Self.context)
        let byID = Dictionary(uniqueKeysWithValues: overview.resourceUsers.map { ($0.id, $0.action) })
        #expect(byID["service:storageScan"] == .some(nil))
        #expect(byID["app:/System/Applications/System Settings.app"] == .quit)
    }
}

/// Stops processes this test starts itself; nothing else is ever signaled.
@Suite(.serialized) struct ProcessTerminatorTests {
    static let context = ActionContext(userID: getuid(), ownPID: getpid())

    /// Runs `script` in `/bin/sh` and returns the shell and its `expectedChildren` children as
    /// sampled processes, once they all run. The sleeps are short, so a failed test leaks nothing for long.
    static func spawn(_ script: String, expectedChildren: Int) async throws -> (Process, [ProcessSample]) {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", script]
        try shell.run()
        var collector = ProcessCollector()
        for _ in 0..<50 {
            let all = collector.scan()
            let tree = ProcessTree(all)
            if let root = tree[shell.processIdentifier] {
                let descendants = tree.descendants(of: root.pid)
                if descendants.count >= expectedChildren { return (shell, [root] + descendants) }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        shell.terminate()
        throw CancellationError()
    }

    /// Kills whatever a failed test left running: only the processes it spawned.
    static func cleanUp(_ processes: [ProcessSample]) {
        for process in processes where ProcessIdentity.isRunning(process) { kill(process.pid, SIGKILL) }
    }

    @Test func stopsATreeChildrenFirst() async throws {
        let (shell, processes) = try await Self.spawn("sleep 30 & sleep 30 & wait", expectedChildren: 2)
        defer { Self.cleanUp(processes) }

        let ordered = ProcessTerminator.childrenFirst(processes)
        #expect(ordered.last?.pid == shell.processIdentifier, "The shell is signaled after its children")

        let result = await ProcessTerminator(context: Self.context, gracePeriod: .seconds(3)).stop(processes)
        #expect(Set(result.signaled) == Set(processes.map(\.pid)))
        #expect(result.survivors.isEmpty)
        #expect(result.refused.isEmpty)
        #expect(processes.allSatisfy { !ProcessIdentity.isRunning($0) })
    }

    @Test func survivorsNeedAForcedStop() async throws {
        // An ignored SIGTERM stays ignored in the `sleep` the shell starts.
        let (_, processes) = try await Self.spawn("trap '' TERM; sleep 30", expectedChildren: 1)
        defer { Self.cleanUp(processes) }

        let terminator = ProcessTerminator(context: Self.context, gracePeriod: .milliseconds(500))
        let polite = await terminator.stop(processes)
        #expect(Set(polite.survivors) == Set(processes.map(\.pid)))

        let forced = await terminator.stop(processes, force: true)
        #expect(forced.survivors.isEmpty)
        #expect(processes.allSatisfy { !ProcessIdentity.isRunning($0) })
    }

    @Test func aReusedPidIsLeftAlone() async throws {
        let (_, processes) = try await Self.spawn("sleep 30", expectedChildren: 0)
        defer { Self.cleanUp(processes) }

        // The same pid with another start time is another process.
        let stale = processes.map { process in
            var copy = process
            copy.startTime = process.startTime.addingTimeInterval(-10)
            return copy
        }
        let result = await ProcessTerminator(context: Self.context, gracePeriod: .milliseconds(200)).stop(stale)
        #expect(result.signaled.isEmpty)
        #expect(Set(result.gone) == Set(processes.map(\.pid)))
        #expect(processes.allSatisfy(ProcessIdentity.isRunning))
    }

    @Test func refusesProtectedProcesses() async {
        let launchd = ProcessSample(pid: 1, parentPID: 0, userID: 0, command: "launchd",
                                    executablePath: "/sbin/launchd", startTime: .distantPast)
        let result = await ProcessTerminator(context: Self.context, gracePeriod: .zero).stop([launchd])
        #expect(result.signaled.isEmpty)
        #expect(result.refused == [1])
    }

    @MainActor @Test func runnerStopsLogsAndRemembers() async throws {
        let (shell, processes) = try await Self.spawn("sleep 30 & wait", expectedChildren: 1)
        defer { Self.cleanUp(processes) }
        let logURL = URL.temporaryDirectory.appending(path: "vitals-actions-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }

        let group = ProcessGroup(id: "other:\(shell.processIdentifier)@0", kind: .other, name: "sh",
                                 rootPID: shell.processIdentifier, pids: processes.map(\.pid).sorted(),
                                 startTime: processes[0].startTime, userID: getuid())
        let user = ResourceUser(group: group, action: .stop, processes: processes)
        let runner = ActionRunner(context: Self.context, gracePeriod: .seconds(3), log: ActionLog(url: logURL))
        var finished = false
        runner.onFinish = { finished = true }

        runner.perform(.stop, on: user)
        #expect(runner.state(of: user.id) == ActionState(action: .stop, force: false))
        for _ in 0..<100 where !finished { try await Task.sleep(for: .milliseconds(50)) }
        #expect(runner.state(of: user.id)?.outcome == .done)

        let lines = try String(contentsOf: logURL, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 1)
        let fields = lines[0].split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        #expect(fields.count == 6)
        #expect(fields[1] == "stop")
        #expect(fields[2] == "other")
        #expect(fields[5] == "done")

        runner.keepOnly([])
        #expect(runner.state(of: user.id) == nil)
    }

    @MainActor @Test func forcedStopReachesOnlyTheSurvivors() async throws {
        let (shell, stubborn) = try await Self.spawn("trap '' TERM; sleep 30", expectedChildren: 1)
        let (_, bystander) = try await Self.spawn("sleep 30", expectedChildren: 0)
        defer { Self.cleanUp(stubborn + bystander) }
        let logURL = URL.temporaryDirectory.appending(path: "vitals-actions-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }

        let group = ProcessGroup(id: "other:\(shell.processIdentifier)@0", kind: .other, name: "sh",
                                 rootPID: shell.processIdentifier, pids: stubborn.map(\.pid).sorted(),
                                 startTime: stubborn[0].startTime, userID: getuid())
        let runner = ActionRunner(context: Self.context, gracePeriod: .milliseconds(500), log: ActionLog(url: logURL))
        var finished = 0
        runner.onFinish = { finished += 1 }

        runner.perform(.stop, on: ResourceUser(group: group, action: .stop, processes: stubborn))
        for _ in 0..<100 where finished < 1 { try await Task.sleep(for: .milliseconds(50)) }
        guard case .stillRunning(let survivors)? = runner.state(of: group.id)?.outcome else {
            Issue.record("Expected survivors, got \(String(describing: runner.state(of: group.id)))")
            return
        }
        #expect(Set(survivors) == Set(stubborn.map(\.pid)))

        // The rows' processes can change between the two confirmations; only the survivors are forced.
        runner.perform(.stop, on: ResourceUser(group: group, action: .stop, processes: stubborn + bystander), force: true)
        for _ in 0..<100 where finished < 2 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(runner.state(of: group.id) == ActionState(action: .stop, force: true, outcome: .done))
        #expect(stubborn.allSatisfy { !ProcessIdentity.isRunning($0) })
        #expect(bystander.allSatisfy(ProcessIdentity.isRunning))

        runner.dismissFinished()
        #expect(runner.states.isEmpty)
    }

    @MainActor @Test func disabledRunnerDoesNothing() {
        let logURL = URL.temporaryDirectory.appending(path: "vitals-actions-\(UUID().uuidString).log")
        let runner = ActionRunner(context: Self.context, log: ActionLog(url: logURL))
        runner.isEnabled = false
        let group = ProcessGroup(id: "app:/Applications/Brave Browser.app", kind: .app, name: "Brave Browser",
                                 rootPID: 3000, pids: [3000], startTime: .now, userID: getuid(),
                                 appBundlePath: "/Applications/Brave Browser.app")
        runner.perform(.quit, on: ResourceUser(group: group, action: .quit))
        #expect(runner.state(of: group.id)?.outcome == .disabled)
        #expect(!FileManager.default.fileExists(atPath: logURL.path))
        runner.dismiss(group.id)
        #expect(runner.state(of: group.id) == nil)
    }
}

@Suite struct ActionLogTests {
    @Test func writesOneLinePerAction() throws {
        let url = URL.temporaryDirectory.appending(path: "vitals-\(UUID().uuidString)/actions.log")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let log = ActionLog(url: url)
        let group = ProcessGroup(id: "nextBuild:3011@0", kind: .nextBuild, name: "shop\tdemo", rootPID: 3011,
                                 pids: [3011, 3012], startTime: .now, userID: 501)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        log.append(.init(date: date, action: .stop, force: false, group: group, pids: [3012, 3011],
                         outcome: .stillRunning([3011])))
        log.append(.init(date: date, action: .stop, force: true, group: group, pids: [3011], outcome: .done))

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == [
            "2027-01-15T08:00:00.000Z\tstop\tnextBuild\tshop demo\t3012 3011\tstill running: 3011",
            "2027-01-15T08:00:00.000Z\tforce-stop\tnextBuild\tshop demo\t3011\tdone",
        ])
    }
}

@Suite struct AlertPolicyTests {
    static func diagnosis(_ level: Level?, at minutes: Double) -> Diagnosis {
        let findings = level.map { [Finding(kind: $0 == .critical ? .memoryExhausted : .diskAlmostFull, level: $0)] } ?? []
        return Diagnosis(date: Date(timeIntervalSince1970: minutes * 60), findings: findings)
    }

    @Test func notifiesWhenTurningRedAtMostEveryInterval() {
        var policy = AlertPolicy()
        #expect(policy.interval == 15 * 60)
        let steps: [(Level?, Double, Bool)] = [
            (nil, 0, false),
            (.critical, 1, true),
            (.critical, 2, false),  // still red
            (nil, 3, false),
            (.critical, 4, false),  // red again within the interval
            (.warning, 10, false),
            (.critical, 17, true),  // from yellow, after the interval
            (.critical, 40, false),
        ]
        for (level, minute, notifies) in steps {
            let finding = policy.update(Self.diagnosis(level, at: minute))
            #expect((finding != nil) == notifies, "minute \(minute)")
            if notifies { #expect(finding?.kind == .memoryExhausted) }
        }
    }
}
