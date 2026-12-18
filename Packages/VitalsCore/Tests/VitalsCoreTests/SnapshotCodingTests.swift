import Foundation
import Testing
import VitalsCore

@Suite struct SnapshotCodingTests {
    static let sample = Snapshot(
        date: Date(timeIntervalSince1970: 1_765_300_000.125),
        memory: MemoryMetrics(
            pressure: .warning,
            availablePercent: 18,
            totalBytes: 16 << 30,
            wiredBytes: 3 << 30,
            purgeableBytes: 1 << 28,
            anonymousBytes: 9 << 30,
            compressedBytes: 2 << 30,
            swapIns: 10,
            swapOuts: 20,
            swap: SwapUsage(totalBytes: 8 << 30, usedBytes: 6 << 30)
        ),
        cpu: CPUMetrics(
            logicalCores: 8, userPercent: 40, systemPercent: 10, idlePercent: 50,
            loadAverage: LoadAverage(oneMinute: 4, fiveMinutes: 3, fifteenMinutes: 2)
        ),
        disk: DiskMetrics(totalBytes: 500_000_000_000, availableBytes: 40_000_000_000, freeBytes: 25_000_000_000),
        thermal: .fair,
        battery: BatteryMetrics(percent: 52, isOnACPower: false, isCharging: false, minutesToEmpty: 95,
                                temperatureCelsius: 31.5, voltage: 12.1, amperage: -1.5),
        processes: [
            ProcessSample(
                pid: 501, parentPID: 1, userID: 501, command: "node",
                executablePath: "/opt/homebrew/bin/node",
                startTime: Date(timeIntervalSince1970: 1_765_290_000.5),
                footprintBytes: 6 << 30, residentBytes: 5 << 30, cpuTimeSeconds: 120.25, cpuPercent: 85.5,
                arguments: ["node", "next", "dev", "--port", "3030"],
                workingDirectory: "/Users/example/web",
                listeningPorts: [3030]
            ),
        ]
    )

    @Test func roundTripsThroughJSON() throws {
        let data = try Snapshot.jsonEncoder().encode(Self.sample)
        let decoded = try Snapshot.jsonDecoder().decode(Snapshot.self, from: data)
        #expect(decoded == Self.sample)
    }

    @Test func encodesDatesAsISO8601WithMilliseconds() throws {
        let json = String(decoding: try Snapshot.jsonEncoder().encode(Self.sample), as: UTF8.self)
        #expect(json.contains(#""date" : "2025-12-09T17:06:40.125Z""#))
    }

    /// Hand-written fixtures leave out what a rule does not need.
    @Test func decodesSparseHandWrittenJSON() throws {
        let json = """
            {
              "date": "2026-12-09T10:00:00Z",
              "memory": { "pressure": "critical", "totalBytes": 17179869184,
                          "swap": { "totalBytes": 18683592704, "usedBytes": 17931468800 } },
              "processes": [
                { "pid": 900, "parentPID": 1, "userID": 501, "command": "next-build",
                  "startTime": "2026-12-09T09:54:00Z", "footprintBytes": 6979321856 }
              ]
            }
            """
        let snapshot = try Snapshot.jsonDecoder().decode(Snapshot.self, from: Data(json.utf8))
        #expect(snapshot.memory?.pressure == .critical)
        #expect(snapshot.memory?.freeBytes == 0)
        #expect(snapshot.cpu == nil)
        #expect(snapshot.processes.first?.name == "next-build")
        #expect(snapshot.processes.first?.cpuPercent == nil)
    }
}

@Suite struct ModelTests {
    @Test func memoryUsedMatchesActivityMonitorFormula() {
        let memory = MemoryMetrics(
            totalBytes: 16, wiredBytes: 3, purgeableBytes: 1, anonymousBytes: 7, compressedBytes: 2)
        #expect(memory.appBytes == 6)
        #expect(memory.usedBytes == 11)
    }

    @Test func appMemoryNeverUnderflows() {
        let memory = MemoryMetrics(totalBytes: 16, purgeableBytes: 5, anonymousBytes: 2)
        #expect(memory.appBytes == 0)
    }

    @Test func processNamePrefersExecutableFileName() {
        let start = Date(timeIntervalSince1970: 0)
        let named = ProcessSample(
            pid: 2, parentPID: 1, userID: 0, command: "StorageManagemen",
            executablePath: "/System/Library/PrivateFrameworks/StorageManagement.framework/StorageManagementService",
            startTime: start)
        let unnamed = ProcessSample(pid: 0, parentPID: 0, userID: 0, command: "kernel_task", startTime: start)
        #expect(named.name == "StorageManagementService")
        #expect(unnamed.name == "kernel_task")
    }

    @Test func appBundleIsTheOutermostApp() {
        let helper = ProcessSample(
            pid: 3, parentPID: 2, userID: 501, command: "Brave Browser H",
            executablePath: "/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/"
                + "Helpers/Brave Browser Helper (Renderer).app/Contents/MacOS/Brave Browser Helper (Renderer)",
            startTime: Date(timeIntervalSince1970: 0))
        let tool = ProcessSample(
            pid: 4, parentPID: 1, userID: 501, command: "node", executablePath: "/opt/homebrew/bin/node",
            startTime: Date(timeIntervalSince1970: 0))
        #expect(helper.appBundlePath == "/Applications/Brave Browser.app")
        #expect(tool.appBundlePath == nil)
    }

    /// The byte search must split paths as Foundation does, whatever characters they hold.
    @Test(arguments: [
        "/Applications/Café ☕️.app/Contents/MacOS/Café", "/Users/me/Cafe\u{301}.app/Contents/MacOS/cafe\u{301}",
        "/Applications/日本.app/Contents/Helpers/日本 Helper.app/Contents/MacOS/x", "/opt/my.app", "/opt/a.apple/tool", "tool",
    ])
    func pathPartsMatchFoundation(path: String) {
        let process = ProcessSample(
            pid: 6, parentPID: 1, userID: 501, command: "x", executablePath: path, startTime: Date(timeIntervalSince1970: 0))
        #expect(process.name == (path as NSString).lastPathComponent)
        #expect(process.appBundlePath == path.range(of: ".app/").map { path[..<$0.lowerBound] + ".app" })
    }

    @Test func memoryFallsBackToResidentSize() {
        var process = ProcessSample(pid: 5, parentPID: 1, userID: 88, command: "WindowServer",
                                    startTime: Date(timeIntervalSince1970: 0), residentBytes: 200)
        #expect(process.memoryBytes == 200)
        process.footprintBytes = 1_400
        #expect(process.memoryBytes == 1_400)
    }

    @Test func batteryPowerIsVoltageTimesCurrent() {
        #expect(BatteryMetrics(voltage: 12, amperage: -1.5).powerWatts == -18)
        #expect(BatteryMetrics(voltage: 12).powerWatts == nil)
    }
}
