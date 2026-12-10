/// System memory, in bytes unless noted. Field names follow `vm_stat`.
public struct MemoryMetrics: Codable, Sendable, Hashable {
    /// The kernel's own verdict; the primary "is RAM a problem" signal.
    public var pressure: MemoryPressure?
    /// Share of memory the kernel considers available, 0–100 (`kern.memorystatus_level`).
    public var availablePercent: Int?
    public var totalBytes: UInt64
    public var freeBytes: UInt64
    public var activeBytes: UInt64
    public var inactiveBytes: UInt64
    public var speculativeBytes: UInt64
    public var wiredBytes: UInt64
    public var purgeableBytes: UInt64
    /// File-backed pages ("Cached Files" in Activity Monitor, together with purgeable).
    public var fileBackedBytes: UInt64
    /// Anonymous pages: memory that apps allocated.
    public var anonymousBytes: UInt64
    /// Physical memory the compressor occupies (`vm_stat` "Pages occupied by compressor").
    public var compressedBytes: UInt64
    /// Pages swapped in and out since boot. The change between snapshots shows active swapping.
    public var swapIns: UInt64
    public var swapOuts: UInt64
    public var swap: SwapUsage?

    public init(
        pressure: MemoryPressure? = nil,
        availablePercent: Int? = nil,
        totalBytes: UInt64,
        freeBytes: UInt64 = 0,
        activeBytes: UInt64 = 0,
        inactiveBytes: UInt64 = 0,
        speculativeBytes: UInt64 = 0,
        wiredBytes: UInt64 = 0,
        purgeableBytes: UInt64 = 0,
        fileBackedBytes: UInt64 = 0,
        anonymousBytes: UInt64 = 0,
        compressedBytes: UInt64 = 0,
        swapIns: UInt64 = 0,
        swapOuts: UInt64 = 0,
        swap: SwapUsage? = nil
    ) {
        self.pressure = pressure
        self.availablePercent = availablePercent
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.activeBytes = activeBytes
        self.inactiveBytes = inactiveBytes
        self.speculativeBytes = speculativeBytes
        self.wiredBytes = wiredBytes
        self.purgeableBytes = purgeableBytes
        self.fileBackedBytes = fileBackedBytes
        self.anonymousBytes = anonymousBytes
        self.compressedBytes = compressedBytes
        self.swapIns = swapIns
        self.swapOuts = swapOuts
        self.swap = swap
    }

    /// Missing byte counts decode as zero, so a hand-written fixture can give only what a rule needs.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func bytes(_ key: CodingKeys) throws -> UInt64 {
            try container.decodeIfPresent(UInt64.self, forKey: key) ?? 0
        }
        self.init(
            pressure: try container.decodeIfPresent(MemoryPressure.self, forKey: .pressure),
            availablePercent: try container.decodeIfPresent(Int.self, forKey: .availablePercent),
            totalBytes: try container.decode(UInt64.self, forKey: .totalBytes),
            freeBytes: try bytes(.freeBytes),
            activeBytes: try bytes(.activeBytes),
            inactiveBytes: try bytes(.inactiveBytes),
            speculativeBytes: try bytes(.speculativeBytes),
            wiredBytes: try bytes(.wiredBytes),
            purgeableBytes: try bytes(.purgeableBytes),
            fileBackedBytes: try bytes(.fileBackedBytes),
            anonymousBytes: try bytes(.anonymousBytes),
            compressedBytes: try bytes(.compressedBytes),
            swapIns: try bytes(.swapIns),
            swapOuts: try bytes(.swapOuts),
            swap: try container.decodeIfPresent(SwapUsage.self, forKey: .swap)
        )
    }

    /// Activity Monitor's "App Memory": anonymous pages that cannot be purged.
    public var appBytes: UInt64 { anonymousBytes.subtractingClamped(purgeableBytes) }

    /// Activity Monitor's "Memory Used": app memory, wired, and compressed.
    public var usedBytes: UInt64 { appBytes + wiredBytes + compressedBytes }
}

/// The kernel's memory pressure level (`kern.memorystatus_vm_pressure_level`).
public enum MemoryPressure: String, Codable, Sendable, CaseIterable {
    case normal, warning, critical
}

public struct SwapUsage: Codable, Sendable, Hashable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64

    public init(totalBytes: UInt64, usedBytes: UInt64) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
    }
}

/// Whole-machine CPU use. Percentages cover all cores together, so they range 0–100.
public struct CPUMetrics: Codable, Sendable, Hashable {
    public var logicalCores: Int
    /// `nil` on the first sample: usage needs two readings.
    public var userPercent: Double?
    public var systemPercent: Double?
    public var idlePercent: Double?
    public var loadAverage: LoadAverage?

    public init(
        logicalCores: Int,
        userPercent: Double? = nil,
        systemPercent: Double? = nil,
        idlePercent: Double? = nil,
        loadAverage: LoadAverage? = nil
    ) {
        self.logicalCores = logicalCores
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.loadAverage = loadAverage
    }
}

public struct LoadAverage: Codable, Sendable, Hashable {
    public var oneMinute: Double
    public var fiveMinutes: Double
    public var fifteenMinutes: Double

    public init(oneMinute: Double, fiveMinutes: Double, fifteenMinutes: Double) {
        self.oneMinute = oneMinute
        self.fiveMinutes = fiveMinutes
        self.fifteenMinutes = fifteenMinutes
    }
}

/// The startup volume's capacity.
public struct DiskMetrics: Codable, Sendable, Hashable {
    public var totalBytes: UInt64
    /// Space available for important data, including purgeable space macOS frees on demand.
    /// This is the number Finder and System Settings show.
    public var availableBytes: UInt64?
    /// Space free right now, without purging (`df`'s "Avail").
    public var freeBytes: UInt64?

    public init(totalBytes: UInt64, availableBytes: UInt64? = nil, freeBytes: UInt64? = nil) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.freeBytes = freeBytes
    }
}

/// `ProcessInfo.ThermalState`. `serious` and above mean the Mac is being throttled.
public enum ThermalState: String, Codable, Sendable, CaseIterable {
    case nominal, fair, serious, critical
}

public struct BatteryMetrics: Codable, Sendable, Hashable {
    /// Charge, 0–100, as shown in the menu bar.
    public var percent: Int?
    /// `true` when drawing from a power adapter (`pmset -g batt`: "AC Power").
    public var isOnACPower: Bool?
    public var isCharging: Bool?
    public var isFullyCharged: Bool?
    /// macOS's estimate; `nil` while it is still calculating or when it does not apply.
    public var minutesToEmpty: Int?
    public var minutesToFull: Int?
    public var temperatureCelsius: Double?
    public var voltage: Double?
    /// Amperes; negative while discharging.
    public var amperage: Double?
    public var cycleCount: Int?

    public init(
        percent: Int? = nil,
        isOnACPower: Bool? = nil,
        isCharging: Bool? = nil,
        isFullyCharged: Bool? = nil,
        minutesToEmpty: Int? = nil,
        minutesToFull: Int? = nil,
        temperatureCelsius: Double? = nil,
        voltage: Double? = nil,
        amperage: Double? = nil,
        cycleCount: Int? = nil
    ) {
        self.percent = percent
        self.isOnACPower = isOnACPower
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
        self.temperatureCelsius = temperatureCelsius
        self.voltage = voltage
        self.amperage = amperage
        self.cycleCount = cycleCount
    }

    /// Watts flowing out of (negative) or into (positive) the battery.
    public var powerWatts: Double? {
        guard let voltage, let amperage else { return nil }
        return voltage * amperage
    }
}

extension UInt64 {
    func subtractingClamped(_ other: UInt64) -> UInt64 {
        self > other ? self - other : 0
    }
}
