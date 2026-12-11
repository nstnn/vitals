import Foundation
import Testing
@testable import VitalsCore

@Suite struct SessionTitleTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func title(_ json: String, pid: Int32 = 42) -> String? {
        ClaudeSessionCollector.title(in: Data(json.utf8), pid: pid, startTime: start)
    }

    @Test func readsTheNameOfTheRunningSession() {
        #expect(Self.title(#"{"pid":42,"startedAt":1800000008000,"name":"Fix login bug","cwd":"/x"}"#) == "Fix login bug")
        #expect(Self.title(#"{"pid":42,"startedAt":1800000008000,"name":"  Two\n lines "}"#) == "Two lines")
    }

    @Test func ignoresLeftoversAndUnknownFormats() {
        #expect(Self.title(#"{"pid":42,"startedAt":1799990000000,"name":"Old session"}"#) == nil, "a reused pid")
        #expect(Self.title(#"{"pid":43,"startedAt":1800000008000,"name":"Other"}"#) == nil)
        #expect(Self.title(#"{"pid":42,"startedAt":1800000008000}"#) == nil)
        #expect(Self.title(#"{"pid":42,"startedAt":1800000008000,"name":" "}"#) == nil)
        #expect(Self.title(#"{"pid":42,"startedAt":"soon","name":"New format"}"#) == nil)
        #expect(Self.title("not json") == nil)
        let collector = ClaudeSessionCollector(folder: URL(filePath: "/nonexistent"))
        #expect(collector.title(pid: 42, startTime: Self.start) == nil)
    }

    static func snapshot() -> Snapshot {
        var snapshot = DiagnosisRuleTests.snapshot(at: 60)
        let index = snapshot.processes.firstIndex { $0.pid == DiagnosisRuleTests.session }!
        snapshot.processes[index].sessionTitle = "Fix login bug"
        return snapshot
    }

    @Test func groupCarriesTheTitleAndKeepsItsFolderName() throws {
        let group = try #require(Classifier.classify(Self.snapshot()).group(containing: DiagnosisRuleTests.session))
        #expect(group.kind == .claudeSession)
        #expect(group.title == "Fix login bug")
        #expect(group.name != group.title)
        #expect(group.id == Classifier.classify(DiagnosisRuleTests.snapshot(at: 60)).group(containing: DiagnosisRuleTests.session)?.id)
    }

    @Test func titlesStayOutOfLogsHistoryAndFixtures() throws {
        let snapshot = Self.snapshot()
        let classification = Classifier.classify(snapshot)
        let group = try #require(classification.group(containing: DiagnosisRuleTests.session))
        let diagnosis = Diagnosis(date: snapshot.date, findings: [
            Finding(kind: .idleSessions, level: .warning, groupIDs: [group.id], count: 1)])

        let line = DiagnosisLog.line(diagnosis, classification: classification, snapshot: snapshot)
        #expect(line.contains(group.name) && !line.contains("login"))

        let history = try JSONEncoder().encode(HistoryFinding(diagnosis.findings[0], classification: classification))
        #expect(!String(decoding: history, as: UTF8.self).contains("login"))

        let fixture = FixtureMaker(homeDirectory: "/Users/dev", userName: "dev").make([snapshot])
        let titles = fixture.snapshots.flatMap(\.processes).compactMap(\.sessionTitle)
        #expect(titles == [FixtureMaker.redacted])
    }
}
