import Foundation
import Testing
@testable import VitalsCore

@Suite struct HistoryTests {
    /// The start of a minute.
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func point(_ minute: Int, cpu: Double = 10, _ findings: [HistoryFinding] = []) -> HistoryPoint {
        HistoryPoint(date: start.addingTimeInterval(Double(minute) * 60), memoryPercent: 50, cpuPercent: cpu,
                     cpuPeakPercent: cpu * 2, findings: findings)
    }

    static let disk = HistoryFinding(Finding(kind: .diskAlmostFull, level: .warning))
    static func memory(_ gigabytes: UInt64, by name: String) -> HistoryFinding {
        HistoryFinding(Finding(kind: .memoryExhausted, level: .critical, bytes: gigabytes << 30),
                       groups: [GroupLabel(kind: .app, name: name)])
    }

    // MARK: - Making points

    @Test func sumsUpAMinute() throws {
        var maker = HistoryMaker()
        var finished: [HistoryPoint] = []
        for second in stride(from: 0.0, through: 60, by: 20) {
            let memory = MemoryMetrics(totalBytes: 16 << 30, wiredBytes: 4 << 30,
                                       swap: SwapUsage(totalBytes: 8 << 30, usedBytes: UInt64(second) << 20))
            let snapshot = DiagnosisRuleTests.snapshot(at: second, idle: 100 - second, memory: memory)
            let classification = Classifier.classify(snapshot)
            let findings = second == 20
                ? [Finding(kind: .diskAlmostFull, level: .warning),
                   Finding(kind: .cpuOverloaded, level: .critical, groupIDs: [classification.groups[0].id])] : []
            if let point = maker.add(snapshot, classification: classification,
                                     diagnosis: Diagnosis(date: snapshot.date, findings: findings)) {
                finished.append(point)
            }
        }
        #expect(finished.count == 1, "the fourth sample opens the next minute")
        let point = try #require(finished.first)
        #expect(point.date == Self.start)
        #expect(point.memoryPercent == 25)
        #expect(point.cpuPercent == 20)
        #expect(point.cpuPeakPercent == 40)
        #expect(point.swapBytes == 40 << 20)
        #expect(point.level == .critical)
        #expect(point.findings.map(\.finding.kind) == [.cpuOverloaded, .diskAlmostFull], "kept though it lasted one sample")
        #expect(point.findings[0].groups.count == 1)
        #expect(point.findings[0].finding.groupIDs.isEmpty)
        #expect(point.topMemory?.memoryBytes ?? 0 > 0)
    }

    // MARK: - Storing

    @Test func storesReadsAndPrunesDays() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vitals-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(folder: folder)
        #expect(await store.points(since: .distantPast).isEmpty)

        let day = 24 * 60
        await store.append(Self.point(0))
        let other = folder.appending(path: "notes.txt")
        try Data("mine".utf8).write(to: other)
        await store.append(Self.point(3 * day, [Self.memory(8, by: "Brave")]))
        // A second copy of Vitals writes the same minute, and a line gets cut off.
        await store.append(Self.point(3 * day, cpu: 30, [Self.memory(8, by: "Brave")]))
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where file.pathExtension == "jsonl" {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("{\"date\":12\n".utf8))
            try handle.close()
        }

        let read = await store.points(since: .distantPast)
        #expect(read == [Self.point(0), Self.point(3 * day, cpu: 30, [Self.memory(8, by: "Brave")])])
        #expect(await store.points(since: Self.start.addingTimeInterval(60)).count == 1)

        await store.append(Self.point(9 * day))
        #expect(await store.points(since: .distantPast).map(\.date) == [Self.point(3 * day).date, Self.point(9 * day).date])
        #expect(FileManager.default.fileExists(atPath: other.path), "only its own files are deleted")
    }

    // MARK: - Summaries

    @Test func mergesSpansKeepingPeaksAndProblems() throws {
        let points = [Self.point(0, cpu: 10), Self.point(1, cpu: 40, [Self.memory(8, by: "Brave"), Self.disk]),
                      Self.point(2, cpu: 10, [Self.disk]), Self.point(5, cpu: 5)]
        let merged = HistorySummary.merge(points, span: 300)
        #expect(merged.map(\.date) == [Self.point(0).date, Self.point(5).date])
        #expect(merged[0].cpuPercent == 20)
        #expect(merged[0].cpuPeakPercent == 80)
        #expect(merged[0].findings.map(\.finding.kind) == [.memoryExhausted, .diskAlmostFull])
        #expect(merged[0].level == .critical)
        #expect(merged[1].level == .ok)
    }

    @Test func breaksTheLineWhereNothingWasMeasured() {
        let segments = HistorySummary.segments([0, 1, 2, 60, 61].map { Self.point($0) }, gap: 150)
        #expect(segments.map(\.count) == [3, 2])
        #expect(HistorySummary.segments([], gap: 150).isEmpty)
    }

    @Test func joinsMinutesIntoEpisodes() {
        let points = [
            Self.point(0, [Self.disk]), Self.point(1, [Self.memory(6, by: "Brave"), Self.disk]),
            Self.point(2, [Self.memory(9, by: "Xcode"), Self.disk]), Self.point(3, [Self.disk]),
            Self.point(30, [Self.memory(7, by: "Brave")]),
        ]
        let episodes = HistorySummary.episodes(points)
        #expect(episodes.map(\.problem.finding.kind) == [.memoryExhausted, .memoryExhausted, .diskAlmostFull])
        #expect(episodes.map(\.duration) == [60, 120, 240])
        #expect(episodes[1].problem.groups.map(\.name) == ["Xcode"], "the cause at its worst")
        #expect(Set(episodes.map(\.id)).count == 3)
    }

    @Test func everyUserListsAllGroupsWithUse() throws {
        let snapshots = try DiagnosisFixtureTests.load([Snapshot].self, "healthy", "window")
        let window = DiagnosisWindow(snapshots)
        let snapshot = try #require(window.latest)
        let classification = try #require(window.classification)
        let users = Overview.everyUser(snapshot: snapshot, classification: classification, diagnosis: Diagnostician.diagnose(window))
        #expect(users.count > Overview.listedGroups)
        #expect(users.map(\.group.memoryBytes) == users.map(\.group.memoryBytes).sorted(by: >))
    }
}
