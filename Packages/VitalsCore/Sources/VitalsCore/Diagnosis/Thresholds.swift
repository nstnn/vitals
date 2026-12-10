import Foundation

/// Every number the diagnosis rules use, in one place, so they can become settings later.
public struct Thresholds: Codable, Sendable, Hashable {
    /// Memory is exhausted when swap use passes this share of the swap total while it grows.
    public var swapUsedFraction: Double = 0.8
    /// How far back swap growth is measured.
    public var swapGrowthWindow: TimeInterval = 60

    /// The CPU is overloaded when idle stays below this percent for `cpuOverloadDuration`.
    public var cpuIdlePercentBelow: Double = 5
    public var cpuOverloadDuration: TimeInterval = 30

    /// This many Next.js builds at once is a warning.
    public var parallelNextBuilds: Int = 2

    /// A Claude Code session is idle when its own processes average under this CPU over
    /// `sessionIdleDuration`. Builds and servers it started are separate groups and do not count.
    public var sessionIdleCPUPercent: Double = 1
    public var sessionIdleDuration: TimeInterval = 5 * 60
    /// This many idle sessions at once is a warning.
    public var idleSessions: Int = 3

    /// A dev server older than this and larger than `devServerMemoryBytes` should be restarted.
    public var devServerUptime: TimeInterval = 2 * 60 * 60
    public var devServerMemoryBytes: UInt64 = 2 << 30

    /// The Storage pane is scanning when its services stay above this CPU for the duration.
    public var storageScanCPUPercent: Double = 20
    public var storageScanDuration: TimeInterval = 10 * 60

    /// Spotlight is indexing when its processes stay above this CPU for the duration.
    public var spotlightCPUPercent: Double = 40
    public var spotlightDuration: TimeInterval = 5 * 60

    /// The camera is in use when its daemons use more CPU than this.
    public var cameraActiveCPUPercent: Double = 1

    /// The startup disk is almost full above this used share.
    public var diskUsedFraction: Double = 0.9

    /// The Mac is throttled from this thermal state up.
    public var throttledThermalState: ThermalState = .serious

    /// A finding must appear in this many consecutive diagnoses before it is shown…
    public var scansToRise: Int = 2
    /// …and be missing from this many before it goes away, so the icon does not flicker.
    public var scansToFall: Int = 3

    /// After a notification that the Mac turned red, the next one waits at least this long.
    public var alertInterval: TimeInterval = 15 * 60

    public init() {}

    public static let `default` = Thresholds()

    /// How much history the rules read. ``DiagnosisWindow`` keeps a little more.
    public var longestDuration: TimeInterval {
        [swapGrowthWindow, cpuOverloadDuration, sessionIdleDuration, storageScanDuration, spotlightDuration].max()!
    }
}
