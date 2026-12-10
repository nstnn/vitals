import Foundation
import Testing
@testable import VitalsCore

/// Windows that recreate real incidents, made by hand or with `vitals-dump --fixture`. Each folder
/// under `Fixtures/Diagnosis` holds a `window.json` (snapshots, oldest first) and an
/// `expected.json` (a ``Verdict``): the level and the findings in order, each naming its groups by
/// root PID. A new folder is picked up without a code change.
@Suite struct DiagnosisFixtureTests {
    static let fixtures: [String] = {
        guard let folder = Bundle.module.url(forResource: "Diagnosis", withExtension: nil, subdirectory: "Fixtures"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return [] }
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }()

    @Test func findsEveryFixture() {
        #expect(Self.fixtures.count >= 7)
        #expect(Self.fixtures.contains("parallel-next-builds"))
    }

    static func load<T: Decodable>(_ type: T.Type, _ fixture: String, _ file: String) throws -> T {
        let url = try #require(Bundle.module.url(
            forResource: file, withExtension: "json", subdirectory: "Fixtures/Diagnosis/\(fixture)"))
        return try Snapshot.jsonDecoder().decode(type, from: Data(contentsOf: url))
    }

    @Test(arguments: fixtures)
    func producesExpectedFindings(_ fixture: String) throws {
        let snapshots = try Self.load([Snapshot].self, fixture, "window")
        let expected = try Self.load(Verdict.self, fixture, "expected")
        let window = DiagnosisWindow(snapshots)
        let diagnosis = Diagnostician.diagnose(window)
        let classification = try #require(window.classification)

        #expect(diagnosis.level == expected.level)
        #expect(diagnosis.findings.map(\.kind) == expected.findings.map(\.kind))
        for (finding, wanted) in zip(diagnosis.findings, expected.findings) {
            let roots = finding.groupIDs.map { classification.group(id: $0)?.rootPID }
            #expect(roots == (wanted.rootPIDs ?? []), "\(finding.kind)")
            if let count = wanted.count { #expect(finding.count == count, "\(finding.kind)") }
            if let port = wanted.port { #expect(finding.port == port, "\(finding.kind)") }
        }
        #expect(diagnosis.headline?.kind == expected.findings.first?.kind)
    }

    @Test func parallelBuildsNameTheirMemory() throws {
        let snapshots = try Self.load([Snapshot].self, "parallel-next-builds", "window")
        let memory = try #require(Diagnostician.diagnose(snapshots).headline)
        #expect(memory.kind == .memoryExhausted)
        // 6.5 + 4.8 + 0.8 GB, within rounding.
        let gigabytes = Double(try #require(memory.bytes)) / Double(1 << 30)
        #expect(abs(gigabytes - 12.1) < 0.01)
    }

    @Test func rulesNeedTheirHistory() throws {
        // Only the latest snapshot of each window: no durations, so the time-based rules stay quiet.
        for fixture in ["storage-scan-stuck", "build-after-idle-session", "parallel-next-builds"] {
            let latest = try #require(try Self.load([Snapshot].self, fixture, "window").last)
            let kinds = Diagnostician.diagnose([latest]).findings.map(\.kind)
            #expect(!kinds.contains(.storageScan))
            #expect(!kinds.contains(.orphanedBuild))
            #expect(!kinds.contains(.cpuOverloaded))
            #expect(!kinds.contains(.memoryExhausted), "swap growth needs an earlier snapshot")
        }
    }
}

@Suite struct DiagnosisRuleTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let session: Int32 = 100
    static let build: Int32 = 200

    static func snapshot(
        at seconds: TimeInterval,
        idle: Double = 80,
        memory: MemoryMetrics? = nil,
        sessionCPU: Double? = 0,
        withSession: Bool = true,
        buildParent: Int32? = nil,
        buildArguments: [String] = ["next-build"],
        buildName: String = "node"
    ) -> Snapshot {
        var processes = [
            ProcessSample(pid: 1, parentPID: 0, userID: 0, command: "launchd", executablePath: "/sbin/launchd", startTime: start),
            ProcessSample(pid: 50, parentPID: 1, userID: 501, command: "zsh", executablePath: "/bin/zsh", startTime: start),
        ]
        if withSession {
            processes.append(ProcessSample(
                pid: session, parentPID: 50, userID: 501, command: "claude", executablePath: "/Users/dev/.local/bin/claude",
                startTime: start, footprintBytes: 300 << 20, cpuPercent: sessionCPU, arguments: ["claude"],
                workingDirectory: "/Users/dev/Code/shop"))
        }
        processes.append(ProcessSample(
            pid: build, parentPID: buildParent ?? (withSession ? session : 1), userID: 501, command: buildName,
            executablePath: "/usr/local/bin/\(buildName)", startTime: start, footprintBytes: 2 << 30, cpuPercent: 150,
            arguments: buildArguments))
        return Snapshot(
            date: start.addingTimeInterval(seconds),
            memory: memory ?? MemoryMetrics(totalBytes: 16 << 30),
            cpu: CPUMetrics(logicalCores: 10, idlePercent: idle),
            processes: processes)
    }

    static func kinds(_ snapshots: [Snapshot]) -> [Finding.Kind] {
        Diagnostician.diagnose(snapshots).findings.map(\.kind)
    }

    @Test func cpuMustStayOverloadedForThirtySeconds() {
        let busy = { (t: TimeInterval) in Self.snapshot(at: t, idle: 2) }
        #expect(!Self.kinds([busy(0), busy(20)]).contains(.cpuOverloaded))
        #expect(Self.kinds([busy(0), busy(30)]).contains(.cpuOverloaded))
        // A break restarts the clock.
        #expect(!Self.kinds([busy(0), Self.snapshot(at: 15, idle: 40), busy(40)]).contains(.cpuOverloaded))
    }

    @Test func memoryNeedsCriticalPressureOrGrowingSwap() {
        func memory(_ pressure: MemoryPressure, used: UInt64) -> MemoryMetrics {
            MemoryMetrics(pressure: pressure, totalBytes: 16 << 30, swap: SwapUsage(totalBytes: 10 << 30, usedBytes: used))
        }
        let full: UInt64 = 9 << 30
        #expect(!Self.kinds([Self.snapshot(at: 0, memory: memory(.warning, used: full)),
                             Self.snapshot(at: 30, memory: memory(.warning, used: full))]).contains(.memoryExhausted))
        #expect(Self.kinds([Self.snapshot(at: 0, memory: memory(.warning, used: full - (1 << 20))),
                            Self.snapshot(at: 30, memory: memory(.warning, used: full))]).contains(.memoryExhausted))
        #expect(Self.kinds([Self.snapshot(at: 0, memory: memory(.critical, used: 0))]).contains(.memoryExhausted))
        // At normal pressure, growing swap is routine paging, not exhaustion.
        #expect(!Self.kinds([Self.snapshot(at: 0, memory: memory(.normal, used: full - (1 << 20))),
                             Self.snapshot(at: 30, memory: memory(.normal, used: full))]).contains(.memoryExhausted))
    }

    @Test func memoryCauseIsTheLargestGroup() throws {
        let snapshot = Self.snapshot(at: 0, memory: MemoryMetrics(pressure: .critical, totalBytes: 16 << 30))
        let finding = try #require(Diagnostician.diagnose([snapshot]).headline)
        let classification = Classifier.classify(snapshot)
        #expect(finding.groupIDs == [try #require(classification.group(containing: Self.build)).id])
        #expect(finding.bytes == 2 << 30)
    }

    @Test func buildIsOrphanedWhenItsSessionIdlesOrExits() {
        let idle = (0...10).map { Self.snapshot(at: Double($0) * 30, sessionCPU: 0.2) }
        #expect(Self.kinds(idle).contains(.orphanedBuild))

        let busy = (0...10).map { Self.snapshot(at: Double($0) * 30, sessionCPU: 5) }
        #expect(!Self.kinds(busy).contains(.orphanedBuild))

        let young = (0...5).map { Self.snapshot(at: Double($0) * 30, sessionCPU: 0) }
        #expect(!Self.kinds(young).contains(.orphanedBuild), "the session has not been watched for 5 minutes")

        // The session exits; the build is adopted by launchd but keeps its ID and its owner.
        let exited = [Self.snapshot(at: 0, sessionCPU: 30), Self.snapshot(at: 10, withSession: false)]
        #expect(Self.kinds(exited).contains(.orphanedBuild))
        #expect(!Self.kinds([Self.snapshot(at: 10, withSession: false)]).contains(.orphanedBuild))
    }

    @Test func buildIsOrphanedOnlyAfterItsSessionIdledWhileItRan() {
        // The session sits quiet for 5 minutes, then starts a build: it is working, not finished.
        let snapshots = (0...20).map { step -> Snapshot in
            let seconds = Double(step) * 30
            var snapshot = Self.snapshot(at: seconds, sessionCPU: 0.2)
            if seconds < 300 {
                snapshot.processes.removeAll { $0.pid == Self.build }
            } else if let index = snapshot.processes.firstIndex(where: { $0.pid == Self.build }) {
                snapshot.processes[index].startTime = Self.start.addingTimeInterval(300)
            }
            return snapshot
        }
        #expect(!Self.kinds(Array(snapshots[...10])).contains(.orphanedBuild), "the build has just started")
        #expect(!Self.kinds(Array(snapshots[...19])).contains(.orphanedBuild), "4.5 minutes into the build")
        #expect(Self.kinds(snapshots).contains(.orphanedBuild), "idle for the build's first 5 minutes")
    }

    @Test func gradleDaemonIsNeverOrphaned() {
        let daemon = (0...10).map {
            Self.snapshot(at: Double($0) * 30, sessionCPU: 0, buildArguments: ["java", "org.gradle.launcher.daemon.bootstrap.GradleDaemon"], buildName: "java")
        }
        #expect(!Self.kinds(daemon).contains(.orphanedBuild))

        let tests = (0...10).map {
            Self.snapshot(at: Double($0) * 30, sessionCPU: 0, buildArguments: ["java", "-jar", "surefirebooter.jar"], buildName: "java")
        }
        #expect(Self.kinds(tests).contains(.orphanedBuild))
    }

    @Test func findingsRankByLevelThenRule() {
        let diagnosis = Diagnosis(date: Self.start, findings: [
            Finding(kind: .thermalThrottling, level: .warning),
            Finding(kind: .cpuOverloaded, level: .critical),
            Finding(kind: .diskAlmostFull, level: .warning),
            Finding(kind: .memoryExhausted, level: .critical),
        ])
        #expect(diagnosis.findings.map(\.kind) == [.memoryExhausted, .cpuOverloaded, .diskAlmostFull, .thermalThrottling])
        #expect(diagnosis.level == .critical)
        #expect(Diagnosis(date: Self.start, findings: []).level == .ok)
    }

    @Test func windowDropsOldEntries() {
        var window = DiagnosisWindow(duration: 60)
        for second in stride(from: 0.0, through: 120, by: 10) {
            window.append(Self.snapshot(at: second))
        }
        #expect(window.entries.first?.date == Self.start.addingTimeInterval(60))
        #expect(window.entries.count == 7)
    }
}

@Suite struct HysteresisTests {
    static let date = Date(timeIntervalSince1970: 0)

    static func diagnosis(_ findings: Finding...) -> Diagnosis {
        Diagnosis(date: date, findings: findings)
    }

    let disk = Finding(kind: .diskAlmostFull, level: .warning)
    let memory = Finding(kind: .memoryExhausted, level: .critical, groupIDs: ["a"])

    @Test func risesAfterTwoScansAndFallsAfterThree() {
        var hysteresis = Hysteresis()
        #expect(hysteresis.update(Self.diagnosis(memory)).level == .ok)
        #expect(hysteresis.update(Self.diagnosis(memory)).level == .critical)
        #expect(hysteresis.update(Self.diagnosis()).level == .critical)
        #expect(hysteresis.update(Self.diagnosis()).level == .critical)
        #expect(hysteresis.update(Self.diagnosis()).level == .ok)
    }

    @Test func aSingleBlipNeverShows() {
        var hysteresis = Hysteresis()
        for _ in 0..<5 {
            #expect(hysteresis.update(Self.diagnosis(memory)).level == .ok)
            #expect(hysteresis.update(Self.diagnosis()).level == .ok)
        }
    }

    @Test func aShortGapDoesNotResetAShownFinding() {
        var hysteresis = Hysteresis()
        _ = hysteresis.update(Self.diagnosis(memory, disk))
        _ = hysteresis.update(Self.diagnosis(memory, disk))
        _ = hysteresis.update(Self.diagnosis(disk))
        _ = hysteresis.update(Self.diagnosis(disk))
        let shown = hysteresis.update(Self.diagnosis(memory, disk))
        #expect(shown.findings.map(\.kind) == [.memoryExhausted, .diskAlmostFull])
    }

    @Test func aChangedCauseKeepsTheFindingAndShowsTheNewCause() {
        var hysteresis = Hysteresis()
        _ = hysteresis.update(Self.diagnosis(memory))
        _ = hysteresis.update(Self.diagnosis(memory))
        var moved = memory
        moved.groupIDs = ["b"]
        #expect(hysteresis.update(Self.diagnosis(moved)).headline?.groupIDs == ["b"])
    }
}
