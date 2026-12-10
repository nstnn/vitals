import Foundation

/// Finds what makes the Mac slow, or is about to. A pure function of a ``DiagnosisWindow``, so
/// recorded windows test it. Every rule that matches becomes a ``Finding``; the most severe
/// one is the verdict.
public enum Diagnostician {
    public static func diagnose(_ snapshots: [Snapshot], thresholds: Thresholds = .default) -> Diagnosis {
        diagnose(DiagnosisWindow(snapshots, duration: thresholds.longestDuration + 60), thresholds: thresholds)
    }

    public static func diagnose(_ window: DiagnosisWindow, thresholds: Thresholds = .default) -> Diagnosis {
        guard let snapshot = window.latest, let classification = window.classification else {
            return Diagnosis(date: .distantPast, findings: [])
        }
        let context = Context(window: window, snapshot: snapshot, groups: classification.groups, thresholds: thresholds)
        let rules: [(Context) -> [Finding]] = [
            memoryExhausted, cpuOverloaded, parallelNextBuilds, orphanedBuilds, bloatedDevServers,
            idleSessions, storageScan, spotlightIndexing, cameraInUse, diskAlmostFull, thermalThrottling,
        ]
        return Diagnosis(date: snapshot.date, findings: rules.flatMap { $0(context) })
    }

    struct Context {
        let window: DiagnosisWindow
        let snapshot: Snapshot
        /// The latest classification, largest memory first.
        let groups: [ProcessGroup]
        let thresholds: Thresholds

        func groups(_ kind: ProcessGroup.Kind) -> [ProcessGroup] { groups.filter { $0.kind == kind } }
        func service(_ service: SystemService) -> ProcessGroup? { groups.first { $0.service == service } }
        func group(id: String) -> ProcessGroup? { groups.first { $0.id == id } }
    }

    // MARK: - Critical

    /// Critical pressure, or swap nearly full and growing while the kernel reports elevated
    /// pressure. macOS sizes the swap total to its use, so "nearly full" holds whenever swap is in
    /// use; at normal pressure some swapping is routine, and alone it turned the icon red several
    /// times an hour with plenty of memory free.
    static func memoryExhausted(_ context: Context) -> [Finding] {
        guard let memory = context.snapshot.memory else { return [] }
        var exhausted = memory.pressure == .critical
        if !exhausted, memory.pressure != .normal, let swap = memory.swap, swap.totalBytes > 0,
           Double(swap.usedBytes) / Double(swap.totalBytes) > context.thresholds.swapUsedFraction,
           let earlier = context.window.recent(context.thresholds.swapGrowthWindow).first,
           earlier.date < context.snapshot.date, let before = earlier.memory {
            exhausted = swap.usedBytes > (before.swap?.usedBytes ?? 0) || memory.swapOuts > before.swapOuts
        }
        guard exhausted else { return [] }
        let cause = cause(in: context.groups) { Double($0.memoryBytes) }
        return [Finding(
            kind: .memoryExhausted, level: .critical, groupIDs: cause.map(\.id), count: cause.count,
            bytes: cause.reduce(0) { $0 + $1.memoryBytes })]
    }

    static func cpuOverloaded(_ context: Context) -> [Finding] {
        let limit = context.thresholds.cpuIdlePercentBelow
        guard let held = context.window.heldDuration({ entry in entry.cpu?.idlePercent.map { $0 < limit } ?? false }),
              held >= context.thresholds.cpuOverloadDuration else { return [] }
        let cause = cause(in: context.groups) { $0.cpuPercent ?? 0 }
        return [Finding(
            kind: .cpuOverloaded, level: .critical, groupIDs: cause.map(\.id), count: cause.count,
            cpuPercent: cause.reduce(0) { $0 + ($1.cpuPercent ?? 0) }, duration: held)]
    }

    /// The largest group by `value`. Builds, dev servers, JVMs and sessions are many of one thing,
    /// so the cause is every group of that kind with at least a tenth of the largest's value:
    /// "3 Next.js builds", not one of them.
    static func cause(in groups: [ProcessGroup], by value: (ProcessGroup) -> Double) -> [ProcessGroup] {
        guard let top = groups.max(by: { (value($0), $1.id) < (value($1), $0.id) }), value(top) > 0 else { return [] }
        let collective: Set<ProcessGroup.Kind> = [.nextBuild, .devServer, .jvmBuild, .claudeSession]
        guard collective.contains(top.kind) else { return [top] }
        return groups
            .filter { $0.kind == top.kind && value($0) >= value(top) / 10 }
            .sorted { (value($0), $1.id) > (value($1), $0.id) }
    }

    // MARK: - Warnings about developer tools

    static func parallelNextBuilds(_ context: Context) -> [Finding] {
        let builds = context.groups(.nextBuild)
        guard builds.count >= context.thresholds.parallelNextBuilds else { return [] }
        return [Finding(
            kind: .parallelNextBuilds, level: .warning, groupIDs: builds.map(\.id), count: builds.count,
            bytes: builds.reduce(0) { $0 + $1.memoryBytes })]
    }

    /// Builds and test runs whose session has exited, or has stayed idle while they ran. A Gradle
    /// daemon outlives its builds by design, so it does not count.
    ///
    /// The idle time must fall within the build's run: a Claude Code session uses almost no CPU
    /// while it waits for an answer, so a session that just started a build after a quiet spell
    /// looked idle, and its new build orphaned.
    static func orphanedBuilds(_ context: Context) -> [Finding] {
        context.groups
            .filter { $0.kind == .nextBuild || ($0.kind == .jvmBuild && $0.jvmTool != .gradle) }
            .compactMap { build in
                guard let session = build.owningSessionID ?? context.window.owningSession(of: build.id) else { return nil }
                let age = context.snapshot.date.timeIntervalSince(build.startTime)
                let finished = context.group(id: session) == nil
                guard finished || (age >= context.thresholds.sessionIdleDuration && isIdle(session, context))
                else { return nil }
                return Finding(
                    kind: .orphanedBuild, level: .warning, groupIDs: [build.id], bytes: build.memoryBytes,
                    cpuPercent: build.cpuPercent, duration: age)
            }
    }

    static func bloatedDevServers(_ context: Context) -> [Finding] {
        context.groups(.devServer).compactMap { server in
            let uptime = context.snapshot.date.timeIntervalSince(server.startTime)
            guard uptime > context.thresholds.devServerUptime,
                  server.memoryBytes > context.thresholds.devServerMemoryBytes else { return nil }
            return Finding(
                kind: .bloatedDevServer, level: .warning, groupIDs: [server.id], bytes: server.memoryBytes,
                port: server.listeningPorts.first, duration: uptime)
        }
    }

    static func idleSessions(_ context: Context) -> [Finding] {
        let idle = context.groups(.claudeSession).filter { isIdle($0.id, context) }
        guard idle.count >= context.thresholds.idleSessions else { return [] }
        return [Finding(
            kind: .idleSessions, level: .warning, groupIDs: idle.map(\.id), count: idle.count,
            bytes: idle.reduce(0) { $0 + $1.memoryBytes })]
    }

    /// A session is idle when the window has watched it for the whole idle duration and its own
    /// processes averaged under the idle CPU over that time.
    static func isIdle(_ sessionID: String, _ context: Context) -> Bool {
        let duration = context.thresholds.sessionIdleDuration
        guard let firstSeen = context.window.entries.first(where: { $0.groups[sessionID] != nil }),
              context.snapshot.date.timeIntervalSince(firstSeen.date) >= duration else { return false }
        let usage = context.window.recent(duration).compactMap { $0.groups[sessionID]?.cpuPercent }
        guard !usage.isEmpty else { return false }
        return usage.reduce(0, +) / Double(usage.count) < context.thresholds.sessionIdleCPUPercent
    }

    // MARK: - Warnings about the system

    static func storageScan(_ context: Context) -> [Finding] {
        sustainedService(
            .storageScan, kind: .storageScan, context: context,
            above: context.thresholds.storageScanCPUPercent, for: context.thresholds.storageScanDuration)
    }

    static func spotlightIndexing(_ context: Context) -> [Finding] {
        sustainedService(
            .spotlight, kind: .spotlightIndexing, context: context,
            above: context.thresholds.spotlightCPUPercent, for: context.thresholds.spotlightDuration)
    }

    static func sustainedService(
        _ service: SystemService, kind: Finding.Kind, context: Context, above limit: Double, for duration: TimeInterval
    ) -> [Finding] {
        guard let group = context.service(service),
              let held = context.window.heldDuration({ ($0.groups[group.id]?.cpuPercent ?? 0) > limit }),
              held >= duration else { return [] }
        return [Finding(kind: kind, level: .warning, groupIDs: [group.id], cpuPercent: group.cpuPercent, duration: held)]
    }

    static func cameraInUse(_ context: Context) -> [Finding] {
        guard let camera = context.service(.camera), let cpu = camera.cpuPercent,
              cpu > context.thresholds.cameraActiveCPUPercent else { return [] }
        return [Finding(kind: .cameraInUse, level: .warning, groupIDs: [camera.id], cpuPercent: cpu)]
    }

    static func diskAlmostFull(_ context: Context) -> [Finding] {
        guard let disk = context.snapshot.disk, disk.totalBytes > 0,
              let available = disk.availableBytes ?? disk.freeBytes else { return [] }
        let used = Double(disk.totalBytes.subtractingClamped(available)) / Double(disk.totalBytes)
        guard used > context.thresholds.diskUsedFraction else { return [] }
        return [Finding(kind: .diskAlmostFull, level: .warning, bytes: available)]
    }

    static func thermalThrottling(_ context: Context) -> [Finding] {
        let states = ThermalState.allCases
        guard let thermal = context.snapshot.thermal,
              states.firstIndex(of: thermal)! >= states.firstIndex(of: context.thresholds.throttledThermalState)!
        else { return [] }
        return [Finding(kind: .thermalThrottling, level: .warning)]
    }
}
