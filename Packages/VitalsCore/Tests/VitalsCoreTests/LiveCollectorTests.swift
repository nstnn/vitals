import Darwin
import Foundation
import Testing
@testable import VitalsCore

/// Smoke tests against this Mac: values exist and fall in sane ranges. Exact values are checked
/// by hand against `vm_stat`, `sysctl`, `top`, `pmset` and `df`.
@Suite struct LiveCollectorTests {
    @Test func memory() throws {
        let memory = try #require(MemoryCollector.read())
        #expect(memory.totalBytes == UInt64(ProcessInfo.processInfo.physicalMemory))
        #expect(memory.pressure != nil)
        #expect((0...100).contains(memory.availablePercent ?? -1))
        #expect(memory.wiredBytes > 0)
        #expect(memory.usedBytes <= memory.totalBytes)
        if let swap = memory.swap {
            #expect(swap.usedBytes <= swap.totalBytes)
        }
    }

    /// macOS updates the whole-machine tick counters only every few hundred milliseconds.
    @Test func cpuTicksAdvance() async throws {
        let first = try #require(CPUCollector.ticks())
        var second = first
        for _ in 0..<30 where second == first {
            try await Task.sleep(for: .milliseconds(100))
            second = try #require(CPUCollector.ticks())
        }
        let metrics = CPUCollector.metrics(previous: first, current: second, logicalCores: 8, loadAverage: nil)
        let total = try #require(metrics.userPercent) + #require(metrics.systemPercent) + #require(metrics.idlePercent)
        #expect(abs(total - 100) < 0.001)
        #expect(CPUCollector.loadAverage() != nil)
        #expect(CPUCollector.logicalCores > 0)
    }

    @Test func disk() throws {
        let disk = try #require(DiskCollector.read())
        let available = try #require(disk.availableBytes)
        let free = try #require(disk.freeBytes)
        #expect(disk.totalBytes > available)
        #expect(available >= free)
    }

    /// Passes on a Mac without a battery too.
    @Test func batteryIsAbsentOrSane() {
        guard let battery = BatteryCollector.read() else { return }
        #expect((0...100).contains(battery.percent ?? -1))
        #expect(battery.isOnACPower != nil)
        if let temperature = battery.temperatureCelsius {
            #expect((0...80).contains(temperature))
        }
    }

    @Test func processScanFindsThisProcessWithFullStatistics() throws {
        var collector = ProcessCollector()
        let processes = collector.scan()
        #expect(processes.count > 50)
        #expect(Set(processes.map(\.pid)).count == processes.count)

        let me = try #require(processes.first { $0.pid == getpid() })
        #expect(me.parentPID == getppid())
        #expect(me.userID == getuid())
        #expect(me.executablePath == Bundle.main.executablePath.map { URL(filePath: $0).resolvingSymlinksInPath().path })
        #expect((me.footprintBytes ?? 0) > 0)
        #expect((me.cpuTimeSeconds ?? 0) > 0)
        #expect(me.startTime < Date())

        let launchd = try #require(processes.first { $0.pid == 1 })
        #expect(launchd.executablePath == "/sbin/launchd")
    }

    @Test func commandLineOfThisProcess() throws {
        var collector = CommandLineCollector()
        let arguments = collector.arguments(pid: getpid())
        #expect(arguments == CommandLine.arguments)
        #expect(CommandLineCollector.workingDirectory(pid: getpid()) == FileManager.default.currentDirectoryPath)
        // Root-owned processes are off limits without root.
        let rootArguments = collector.arguments(pid: 1)
        #expect(rootArguments == nil)
    }

    @Test func listeningPortOfThisProcess() throws {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(socket >= 0)
        defer { close(socket) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && listen(socket, 1) == 0 && getsockname(socket, $0, &length) == 0
            }
        }
        try #require(bound)
        let port = UInt16(bigEndian: address.sin_port)

        let ports = try #require(PortCollector.listeningTCPPorts(pid: getpid()))
        #expect(ports.contains(port))
        #expect(PortCollector.listeningTCPPorts(pid: 1) == nil)
    }

    @Test func processStatusToolReadsRootProcesses() throws {
        let entries = ProcessStatusTool.read()
        let launchd = try #require(entries[1])
        #expect(launchd.residentBytes > 0)
    }

    @Test func samplerFillsRatesFromTheSecondSampleOn() async throws {
        let me = getuid()
        let sampler = Sampler(options: Sampler.Options(
            readsCommandLine: { $0.pid == getpid() },
            readsListeningPorts: { $0.userID == me }
        ))
        let first = await sampler.sample()
        #expect(first.cpu?.idlePercent == nil)
        #expect(first.processes.first { $0.pid == getpid() }?.cpuPercent == nil)

        // The tick counters behind CPU use can stay unchanged for a few hundred milliseconds.
        var second = first
        for _ in 0..<10 where second.cpu?.idlePercent == nil {
            try await Task.sleep(for: .milliseconds(300))
            second = await sampler.sample()
        }
        #expect(second.memory != nil)
        #expect(second.disk != nil)
        #expect(second.thermal != nil)
        #expect(second.cpu?.idlePercent != nil)

        let current = try #require(second.processes.first { $0.pid == getpid() })
        #expect(current.cpuPercent != nil)
        #expect(current.arguments == CommandLine.arguments)
        #expect(current.listeningPorts != nil)

        // Root processes get their figures from ps instead.
        let launchd = try #require(second.processes.first { $0.pid == 1 })
        #expect(launchd.footprintBytes == nil)
        #expect(launchd.residentBytes != nil)
        #expect(launchd.cpuPercent != nil)
        #expect(launchd.arguments == nil)
    }

    @Test func samplerReusesTheLastProcessScanWhenAsked() async {
        let sampler = Sampler()
        let first = await sampler.sample()
        let second = await sampler.sample(scanningProcesses: false)
        #expect(!first.processes.isEmpty)
        #expect(second.processes == first.processes)
        #expect(second.date > first.date)
        #expect(second.disk == first.disk)
    }

    @MainActor @Test func monitorPublishesSnapshotsUntilStopped() async throws {
        let monitor = Monitor(interval: .milliseconds(100), processInterval: .milliseconds(200))
        monitor.start()
        defer { monitor.stop() }
        for _ in 0..<50 where monitor.snapshot?.cpu?.idlePercent == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(monitor.snapshot?.cpu?.idlePercent != nil)
        #expect(monitor.snapshot?.processes.isEmpty == false)
        monitor.stop()
        #expect(!monitor.isRunning)
    }

    @Test func samplerCanSkipProcesses() async {
        let sampler = Sampler(options: Sampler.Options(includesProcesses: false))
        let snapshot = await sampler.sample()
        #expect(snapshot.processes.isEmpty)
        #expect(snapshot.memory != nil)
    }
}
