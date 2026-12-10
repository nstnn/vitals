import SwiftUI
import VitalsCore

/// One row per metric. A value that could not be read shows "—".
struct MetricsView: View {
    let snapshot: Snapshot

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            row("Memory", memory)
            row("Swap", swap)
            row("CPU", cpu)
            row("Disk", disk)
            if let battery = snapshot.battery {
                row("Battery", Self.describe(battery))
            }
            row("Thermal", snapshot.thermal.map(Self.describe))
            row("Processes", snapshot.processes.isEmpty ? nil : snapshot.processes.count.formatted())
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: String?) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(verbatim: value ?? "—")
                .monospacedDigit()
        }
    }

    private var memory: String? {
        guard let memory = snapshot.memory else { return nil }
        let used = Self.memoryBytes(memory.usedBytes)
        let total = Self.memoryBytes(memory.totalBytes)
        return Self.join(
            memory.pressure.map(Self.describe),
            String(localized: "\(used) of \(total) used")
        )
    }

    private var swap: String? {
        guard let swap = snapshot.memory?.swap else { return nil }
        let used = Self.memoryBytes(swap.usedBytes)
        let total = Self.memoryBytes(swap.totalBytes)
        return String(localized: "\(used) of \(total)")
    }

    private var cpu: String? {
        guard let cpu = snapshot.cpu else { return nil }
        let idle = cpu.idlePercent.map { String(localized: "\(Self.percent($0)) idle") }
        let load = cpu.loadAverage.map {
            String(localized: "load \($0.oneMinute.formatted(.number.precision(.fractionLength(2))))")
        }
        return Self.join(idle, load)
    }

    private var disk: String? {
        guard let disk = snapshot.disk, let available = disk.availableBytes else { return nil }
        let free = Self.fileBytes(available)
        let total = Self.fileBytes(disk.totalBytes)
        return String(localized: "\(free) available of \(total)")
    }

    private static func describe(_ battery: BatteryMetrics) -> String? {
        let state: String? = if battery.isCharging == true {
            String(localized: "Charging")
        } else if battery.isOnACPower == true {
            battery.isFullyCharged == true ? String(localized: "Charged") : String(localized: "Plugged in")
        } else if battery.isOnACPower == false {
            String(localized: "On battery")
        } else {
            nil
        }
        let time: String? = if battery.isCharging == true, let minutes = battery.minutesToFull, minutes > 0 {
            String(localized: "\(duration(minutes: minutes)) to full")
        } else if battery.isOnACPower == false, let minutes = battery.minutesToEmpty {
            String(localized: "\(duration(minutes: minutes)) left")
        } else {
            nil
        }
        let temperature = battery.temperatureCelsius.map {
            Measurement(value: $0, unit: UnitTemperature.celsius).formatted(
                .measurement(width: .abbreviated, usage: .asProvided,
                             numberFormatStyle: .number.precision(.fractionLength(0))))
        }
        return join(battery.percent.map { percent(Double($0)) }, state, time, temperature)
    }

    private static func describe(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: String(localized: "Normal pressure")
        case .warning: String(localized: "Elevated pressure")
        case .critical: String(localized: "High pressure")
        }
    }

    private static func describe(_ thermal: ThermalState) -> String {
        switch thermal {
        case .nominal: String(localized: "Normal")
        case .fair: String(localized: "Elevated")
        case .serious: String(localized: "High")
        case .critical: String(localized: "Critical")
        }
    }

    private static func join(_ parts: String?...) -> String? {
        let present = parts.compactMap(\.self)
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }

    private static func memoryBytes(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .memory))
    }

    private static func fileBytes(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }

    private static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private static func duration(minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
