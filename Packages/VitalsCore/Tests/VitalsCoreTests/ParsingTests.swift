import Foundation
import Testing
@testable import VitalsCore

@Suite struct CPUMathTests {
    @Test func firstSampleHasNoUsage() {
        let metrics = CPUCollector.metrics(
            previous: nil, current: CPUTicks(user: 1, system: 1, idle: 1, nice: 0), logicalCores: 8, loadAverage: nil)
        #expect(metrics.logicalCores == 8)
        #expect(metrics.idlePercent == nil)
    }

    @Test func usageSplitsTickDeltasAndCountsNiceAsUser() {
        let previous = CPUTicks(user: 100, system: 50, idle: 800, nice: 10)
        let current = CPUTicks(user: 130, system: 70, idle: 840, nice: 20)
        let metrics = CPUCollector.metrics(previous: previous, current: current, logicalCores: 8, loadAverage: nil)
        #expect(metrics.userPercent == 40)
        #expect(metrics.systemPercent == 20)
        #expect(metrics.idlePercent == 40)
    }

    @Test func usageSurvivesCounterWrap() {
        // Deltas: user 30, idle 70 ticks.
        let previous = CPUTicks(user: .max - 19, system: 0, idle: .max - 59, nice: 0)
        let current = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)
        let metrics = CPUCollector.metrics(previous: previous, current: current, logicalCores: 8, loadAverage: nil)
        #expect(metrics.userPercent == 30)
        #expect(metrics.idlePercent == 70)
    }

    @Test func processPercentIsCPUTimeOverWallTime() {
        #expect(Sampler.cpuPercent(from: 10, to: 13, elapsed: 2) == 150)
        #expect(Sampler.cpuPercent(from: 10, to: 9, elapsed: 2) == nil)
        #expect(Sampler.cpuPercent(from: 10, to: 11, elapsed: 0) == nil)
    }
}

@Suite struct CommandLineParserTests {
    /// argc, executable path, padding, arguments, environment.
    static func buffer(argc: Int32, path: String, padding: Int, arguments: [String], environment: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: argc) { Array($0) }
        bytes += Array(path.utf8) + [0] + [UInt8](repeating: 0, count: padding)
        for text in arguments + environment { bytes += Array(text.utf8) + [0] }
        return bytes
    }

    @Test func readsArgumentsAndIgnoresEnvironment() {
        let bytes = Self.buffer(
            argc: 3, path: "/opt/homebrew/bin/node", padding: 5,
            arguments: ["node", "next", "build"], environment: ["API_TOKEN=secret"])
        #expect(CommandLineCollector.parseArguments(bytes[...]) == ["node", "next", "build"])
    }

    @Test func keepsEmptyArgumentsAfterTheFirst() {
        let bytes = Self.buffer(argc: 3, path: "/bin/echo", padding: 0, arguments: ["echo", "", "x"], environment: [])
        #expect(CommandLineCollector.parseArguments(bytes[...]) == ["echo", "", "x"])
    }

    @Test func stopsAtTheEndOfATruncatedBuffer() {
        let bytes = Self.buffer(argc: 4, path: "/bin/sh", padding: 1, arguments: ["sh", "-c"], environment: [])
        #expect(CommandLineCollector.parseArguments(bytes[...]) == ["sh", "-c"])
    }

    @Test func rejectsTooShortOrNegativeCount() {
        #expect(CommandLineCollector.parseArguments([1, 0][...]) == nil)
        #expect(CommandLineCollector.parseArguments(Self.buffer(
            argc: -1, path: "/bin/sh", padding: 0, arguments: [], environment: [])[...]) == nil)
    }
}

@Suite struct ProcessStatusToolTests {
    @Test func parsesPidCPUAndResidentKiB() {
        let output = """
                1   0.0  23472
              407  31.7 197312
            garbage line
            52535   1.5      8 extra
            """
        let entries = ProcessStatusTool.parse(output)
        #expect(entries.count == 2)
        #expect(entries[407] == .init(cpuPercent: 31.7, residentBytes: 197_312 * 1024))
        #expect(entries[1]?.residentBytes == 23_472 * 1024)
    }
}
