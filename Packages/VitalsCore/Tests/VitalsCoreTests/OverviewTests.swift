import Foundation
import Observation
import Synchronization
import Testing
@testable import VitalsCore

@Suite struct OverviewTests {
    static func overview(_ fixture: String) throws -> Overview {
        let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, fixture, "window")
        let window = DiagnosisWindow(snapshots)
        return Overview(
            snapshot: try #require(window.latest),
            classification: try #require(window.classification),
            diagnosis: Diagnostician.diagnose(window))
    }

    @Test func flaggedGroupsComeFirstInFindingOrder() throws {
        let overview = try Self.overview("parallel-next-builds")
        #expect(overview.level == .critical)
        #expect(overview.headline?.kind == .memoryExhausted)
        #expect(overview.warnings.map(\.kind) == [.cpuOverloaded, .parallelNextBuilds])

        let users = overview.resourceUsers
        #expect(users.prefix(3).map(\.group.rootPID) == [3011, 3021, 3031])
        #expect(users.prefix(3).allSatisfy { $0.level == .critical })
        #expect(users[0].findings.map(\.kind) == [.memoryExhausted, .cpuOverloaded, .parallelNextBuilds])
        #expect(users.dropFirst(3).allSatisfy { $0.level == .ok })

        let headline = try #require(overview.headline)
        #expect(overview.groups(of: headline).map(\.rootPID) == [3011, 3021, 3031])
    }

    @Test func metersFollowTheShownFindings() throws {
        let critical = try Self.overview("parallel-next-builds")
        #expect(critical.memory?.level == .critical)
        #expect(critical.cpu?.level == .critical)
        #expect(critical.disk?.level == .ok)

        let full = try Self.overview("idle-sessions-full-disk-hot")
        #expect(full.disk?.level == .warning)
        #expect(full.memory?.level == .ok)
        let disk = try #require(full.disk)
        #expect(abs(disk.fraction - (1 - 30.0 / 494)) < 0.01, "30 GiB of 494 GiB available")

        let healthy = try Self.overview("healthy")
        #expect([healthy.memory, healthy.cpu, healthy.disk].allSatisfy { $0?.level == .ok })
        #expect(abs(try #require(healthy.cpu).fraction - 0.12) < 0.001)
    }

    @Test func healthyListsTheLargestGroups() throws {
        let overview = try Self.overview("healthy")
        #expect(overview.level == .ok)
        #expect(overview.headline == nil)
        #expect(overview.warnings.isEmpty)
        let users = overview.resourceUsers
        #expect(users.count == Overview.listedGroups)
        #expect(users.allSatisfy { $0.findings.isEmpty })
        let memory = users.map(\.group.memoryBytes)
        #expect(memory == memory.sorted(by: >))
        #expect(!users.contains { $0.group.service == .kernel }, "kernel_task has no readable values")
    }

    @Test func idleSessionsAreListedWithTheirFinding() throws {
        let overview = try Self.overview("idle-sessions-full-disk-hot")
        let users = overview.resourceUsers
        #expect(users.prefix(3).map(\.group.rootPID) == [8021, 8011, 8001])
        #expect(users.prefix(3).allSatisfy { $0.findings.map(\.kind) == [.idleSessions] })
        // Besides the flagged sessions, half the usual number of groups.
        #expect(users.count == 3 + Overview.listedGroups / 2)
    }

    @Test func buildKnowsItsSessionAndUptime() throws {
        let overview = try Self.overview("build-after-idle-session")
        let build = try #require(overview.resourceUsers.first)
        #expect(build.group.rootPID == 4011)
        #expect(build.findings.map(\.kind) == [.orphanedBuild])
        #expect(build.owningSession?.rootPID == 4001)
        #expect(build.uptime > 0)
        let memory = build.processes.map { $0.memoryBytes ?? 0 }
        #expect(memory == memory.sorted(by: >))
        #expect(Set(build.processes.map(\.pid)) == Set(build.group.pids))
    }

    @Test func busyGroupsAreListedWhateverTheirMemory() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var processes = [ProcessSample(
            pid: 1, parentPID: 0, userID: 0, command: "launchd", executablePath: "/sbin/launchd", startTime: start)]
        // Ten apps of 1–10 GB, and a small tool that keeps a core busy.
        for index in 1...10 {
            processes.append(ProcessSample(
                pid: Int32(100 + index), parentPID: 1, userID: 501, command: "App\(index)",
                executablePath: "/Applications/App\(index).app/Contents/MacOS/App\(index)", startTime: start,
                footprintBytes: UInt64(index) << 30, cpuPercent: 1))
        }
        processes.append(ProcessSample(
            pid: 900, parentPID: 1, userID: 501, command: "spin", executablePath: "/usr/local/bin/spin",
            startTime: start, footprintBytes: 10 << 20, cpuPercent: 99))
        let snapshot = Snapshot(date: start.addingTimeInterval(60), processes: processes)
        let overview = Overview(
            snapshot: snapshot, classification: Classifier.classify(snapshot),
            diagnosis: Diagnosis(date: snapshot.date, findings: []))

        let roots = overview.resourceUsers.map(\.group.rootPID)
        #expect(roots == [110, 109, 108, 107, 106, 105, 900])
        #expect(overview.memory == nil && overview.cpu == nil && overview.disk == nil && overview.battery == nil)
    }

    @Test func findingsAboutGoneGroupsAreSkipped() {
        let snapshot = Snapshot(date: .now, processes: [])
        let finding = Finding(kind: .bloatedDevServer, level: .warning, groupIDs: ["devServer:1@0"])
        let overview = Overview(
            snapshot: snapshot, classification: Classifier.classify(snapshot),
            diagnosis: Diagnosis(date: snapshot.date, findings: [finding]))
        #expect(overview.resourceUsers.isEmpty)
        #expect(overview.groups(of: finding).isEmpty)
        #expect(overview.headline == finding)
    }

    @MainActor @Test func monitorReplaysAFixture() throws {
        let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, "parallel-next-builds", "window")
        let monitor = Monitor(replaying: snapshots)
        #expect(monitor.snapshot == snapshots.last)
        #expect(monitor.diagnosis.findings.map(\.kind) == [.memoryExhausted, .cpuOverloaded, .parallelNextBuilds])
        #expect(monitor.overview?.level == .critical)
        #expect(monitor.level == .critical)
        #expect(monitor.shown?.snapshot == snapshots.last)
        #expect(monitor.shown?.overview == monitor.overview)
        monitor.start()
        #expect(!monitor.isRunning, "a replay never samples")
    }

    /// The menu bar icon observes only the level, so a sample that keeps it must not redraw the icon.
    @MainActor @Test func levelChangesOnlyWithTheVerdict() {
        let monitor = Monitor()
        #expect(monitor.level == nil)
        #expect(monitor.shown == nil)
        let changes = Mutex(0)
        func publish(_ findings: [Finding]) {
            let snapshot = Snapshot(date: .now, processes: [])
            withObservationTracking { _ = monitor.level } onChange: { changes.withLock { $0 += 1 } }
            monitor.publish(snapshot, Classifier.classify(snapshot), Diagnosis(date: snapshot.date, findings: findings))
        }
        publish([])
        #expect(monitor.level == .ok)
        #expect(changes.withLock { $0 } == 1)
        publish([])
        publish([])
        #expect(changes.withLock { $0 } == 1)
        publish([Finding(kind: .diskAlmostFull, level: .warning)])
        #expect(monitor.level == .warning)
        #expect(changes.withLock { $0 } > 1)
    }
}
