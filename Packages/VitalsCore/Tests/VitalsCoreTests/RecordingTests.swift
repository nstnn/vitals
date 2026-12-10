import Foundation
import Testing
@testable import VitalsCore

@Suite struct RecorderTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func keepsRecentSnapshotsAndThinsOlderOnes() throws {
        var recorder = Recorder(duration: 660, fullResolution: 90, spacing: 60)
        for second in stride(from: 0.0, through: 900, by: 3) {
            recorder.append(Snapshot(date: Self.start.addingTimeInterval(second)))
        }
        let dates = recorder.snapshots.map { $0.date.timeIntervalSince(Self.start) }
        let latest = try #require(dates.last)
        #expect(latest == 900)
        #expect(dates.allSatisfy { $0 >= latest - 660 }, "nothing older than the window")
        #expect(dates.filter { $0 >= latest - 90 } == Array(stride(from: latest - 90, through: latest, by: 3)))
        let older = dates.filter { $0 < latest - 90 }
        #expect(zip(older, older.dropFirst()).allSatisfy { $1 - $0 >= 60 })
        #expect(older.count >= 9, "about one a minute over the older nine and a half minutes")
        #expect(recorder.snapshots.count < 45)
    }

    @Test func thinnedRecordingReplaysToTheSameVerdict() throws {
        // A build left running by an idle session needs five minutes of history to show.
        let snapshots = (0...200).map { DiagnosisRuleTests.snapshot(at: Double($0) * 3, sessionCPU: 0.2) }
        var recorder = Recorder()
        for snapshot in snapshots { recorder.append(snapshot) }
        #expect(recorder.snapshots.count < snapshots.count / 3)
        let full = Verdict.replaying(snapshots)
        #expect(full.findings.map(\.kind).contains(.orphanedBuild))
        #expect(Verdict.replaying(recorder.snapshots) == full)
    }
}

@Suite struct RecordingTests {
    @Test @MainActor func writesAReplayableFolder() throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: "vitals-recording-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let snapshots = (0...3).map { DiagnosisRuleTests.snapshot(at: Double($0) * 10, idle: 2) }
        let shown = Verdict(level: .warning, findings: [.init(kind: .parallelNextBuilds, rootPIDs: [200], count: 2)])
        let recording = Recording(snapshots: snapshots, shown: shown, date: RecorderTests.start)

        let first = try recording.write(into: parent)
        let second = try recording.write(into: parent)
        #expect(first != second, "a second recording in the same second gets its own folder")
        #expect(FileManager.default.fileExists(atPath: first.appending(path: "window.json").path))

        let read = try Recording(contentsOf: first)
        #expect(read.snapshots == snapshots)
        #expect(read.shown == shown)
        // window.json is a fixture's window and replays in the app.
        let monitor = try Monitor(replayingContentsOf: first.appending(path: "window.json"))
        let level = monitor.diagnosis.level
        #expect(level == .critical)
    }

    @Test func expectedFilesDecodeAsVerdicts() throws {
        for fixture in DiagnosisFixtureTests.fixtures {
            let verdict = try DiagnosisFixtureTests.load(Verdict.self, fixture, "expected")
            let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, fixture, "window")
            let replayed = Verdict.replaying(snapshots)
            #expect(replayed.level == verdict.level, "\(fixture)")
            #expect(replayed.findings.map(\.kind) == verdict.findings.map(\.kind), "\(fixture)")
        }
    }
}

@Suite struct DiagnosisLogTests {
    @Test func writesOneReadableLinePerChange() throws {
        let snapshot = DiagnosisRuleTests.snapshot(at: 0, memory: MemoryMetrics(pressure: .critical, totalBytes: 16 << 30))
        let classification = Classifier.classify(snapshot)
        let diagnosis = Diagnostician.diagnose([snapshot])
        let line = DiagnosisLog.line(diagnosis, classification: classification, snapshot: snapshot)
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        #expect(fields.count == 4)
        #expect(fields[1] == "critical")
        #expect(fields[2].hasPrefix("memoryExhausted: count 1 · 2.0 GB · node"), "\(line)")
        #expect(fields[3] == "pressure critical · used 0.0 GB · CPU idle 80%")

        let ok = DiagnosisLog.line(Diagnosis(date: RecorderTests.start, findings: []), classification: nil, snapshot: nil)
        #expect(ok.hasSuffix("\tok\t\t"))

        let url = FileManager.default.temporaryDirectory.appending(path: "vitals-log-\(UUID().uuidString)/diagnosis.log")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let log = DiagnosisLog(url: url)
        log.appendStart()
        log.append(diagnosis, classification: classification, snapshot: snapshot)
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].split(separator: "\t")[1] == "start")
    }
}

@Suite struct FixtureMakerTests {
    static let home = "/Users/alice"

    static func process(
        _ pid: Int32, _ parent: Int32, _ command: String, path: String?, memory: UInt64 = 10 << 20,
        cpu: Double = 0, arguments: [String]? = nil, cwd: String? = nil
    ) -> ProcessSample {
        ProcessSample(
            pid: pid, parentPID: parent, userID: 501, command: command, executablePath: path,
            startTime: RecorderTests.start, footprintBytes: memory, cpuPercent: cpu,
            arguments: arguments, workingDirectory: cwd)
    }

    @Test func scrubsPrivateTextButKeepsWhatTheRulesRead() throws {
        let project = "\(Self.home)/Code/secret-project"
        let server = Self.process(
            300, 1, "node", path: "\(Self.home)/.nvm/versions/node/v22.0.0/bin/node", memory: 3 << 30,
            arguments: ["node", "\(project)/node_modules/.bin/next", "dev", "--token", "abc",
                        "--api-key=xyz", "DB_PASSWORD=hunter2", "{\"env\":{\"KEY\":\"v\"}}",
                        "--session=8f14e45f-ceea-467f-a0e6-1234567890ab", "--owner=alice", "alice@corp.example.org",
                        "next@15.5.0", "--disable-background-timer-throttling"],
            cwd: project)
        let snapshot = Snapshot(
            date: RecorderTests.start,
            memory: MemoryMetrics(totalBytes: 16 << 30),
            processes: [Self.process(1, 0, "launchd", path: "/sbin/launchd"), server])
        let result = FixtureMaker(homeDirectory: Self.home, userName: "alice").make([snapshot])
        let scrubbed = try #require(result.snapshots.last?.processes.first { $0.pid == 300 })

        #expect(scrubbed.workingDirectory == "/Users/me/Projects/project-1")
        #expect(scrubbed.executablePath == "/Users/me/.nvm/versions/node/v22.0.0/bin/node")
        #expect(scrubbed.arguments == [
            "node", "/Users/me/Projects/project-1/node_modules/.bin/next", "dev", "--token", "REDACTED",
            "--api-key=REDACTED", "DB_PASSWORD=REDACTED", "REDACTED",
            "--session=REDACTED", "--owner=me", "user@example.com",
            "next@15.5.0", "--disable-background-timer-throttling",
        ])
        #expect(result.redactions == 5)
        #expect(result.replacements.contains { $0.original == project })
        #expect(result.verdict == result.originalVerdict)
        let classification = Classifier.classify(try #require(result.snapshots.last))
        #expect(classification.group(containing: 300)?.kind == .devServer)
    }

    @Test func dropsProcessesNoRuleNeedsAndKeepsTheVerdict() throws {
        var snapshots = (0...3).map { DiagnosisRuleTests.snapshot(at: Double($0) * 10, idle: 2) }
        for index in snapshots.indices {
            // Forty small apps, each in its own bundle, that no rule reads.
            snapshots[index].processes += (0..<40).map { number in
                Self.process(1000 + Int32(number), 1, "Tool\(number)",
                             path: "/Applications/Tool\(number).app/Contents/MacOS/Tool\(number)",
                             memory: UInt64(number + 1) << 20)
            }
        }
        let result = FixtureMaker(homeDirectory: "/Users/dev", userName: "dev").make(snapshots)
        #expect(result.isPruned)
        #expect(result.verdict == result.originalVerdict)
        #expect(result.originalVerdict.findings.map(\.kind) == [.cpuOverloaded])
        let pids = Set(try #require(result.snapshots.last).processes.map(\.pid))
        #expect(pids.isSuperset(of: [1, 50, DiagnosisRuleTests.session, DiagnosisRuleTests.build]), "the session, the build and their ancestors")
        #expect(pids.contains(1039), "one of the largest groups")
        #expect(!pids.contains(1000), "a small app no rule reads")
        #expect(result.processCounts.after < result.processCounts.before)
    }
}
