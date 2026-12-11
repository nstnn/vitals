import SwiftUI
import VitalsCore

/// The key metrics: a meter and one or two lines each. A value that could not be read shows "—".
struct MetricsView: View {
    let snapshot: Snapshot
    let overview: Overview

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
            row("Memory", overview.memory, memory, memoryDetail)
            row("CPU", overview.cpu, cpu, cpuDetail)
            row("Disk", overview.disk, disk, nil)
            if let battery = snapshot.battery {
                row("Battery", overview.battery, Self.charge(battery), Format.join(Self.time(battery), Self.temperature(battery), hot))
            } else {
                row("Thermal", nil, snapshot.thermal.map(Self.describe), nil)
            }
        }
    }

    private func row(_ label: LocalizedStringKey, _ meter: Meter?, _ value: String?, _ detail: String?) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            MeterBar(meter: meter)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: value ?? "—")
                if let detail {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            // Long values shrink a little rather than wrap, so a row keeps its height.
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gridColumnAlignment(.leading)
        }
    }

    // MARK: - Values

    private var memory: String? {
        guard let memory = snapshot.memory else { return nil }
        let used = Format.memory(memory.usedBytes)
        let total = Format.memory(memory.totalBytes)
        return String(localized: "\(used) of \(total) used", comment: "Memory row: memory used, then installed memory.")
    }

    private var memoryDetail: String? {
        guard let memory = snapshot.memory else { return nil }
        let swap = memory.swap.flatMap { swap -> String? in
            guard swap.usedBytes > 0 else { return nil }
            return String(localized: "Swap \(Format.memory(swap.usedBytes)) of \(Format.memory(swap.totalBytes))",
                          comment: "Memory row: swap used, then swap size. Example: Swap 6.3 GB of 8 GB.")
        }
        return Format.join(memory.pressure.map(Self.describe), swap)
    }

    private var cpu: String? {
        guard let idle = snapshot.cpu?.idlePercent else { return nil }
        return String(localized: "\(Format.percent(100 - idle)) in use", comment: "CPU row: share of all cores in use.")
    }

    private var cpuDetail: String? {
        guard let cpu = snapshot.cpu, let load = cpu.loadAverage else { return nil }
        return String(
            localized: "Load \(load.oneMinute.formatted(.number.precision(.fractionLength(1)))) on \(String(cpu.logicalCores)) cores",
            comment: "CPU row: one-minute load average, then the number of CPU cores. Example: Load 3.4 on 10 cores.")
    }

    private var disk: String? {
        guard let disk = snapshot.disk, let available = disk.availableBytes ?? disk.freeBytes else { return nil }
        return String(localized: "\(Format.file(available)) available of \(Format.file(disk.totalBytes))",
                      comment: "Disk row: free space, then disk size.")
    }

    /// The thermal state when it is above normal, for the battery row.
    private var hot: String? {
        guard let thermal = snapshot.thermal, thermal != .nominal else { return nil }
        return Self.describe(thermal)
    }

    private static func charge(_ battery: BatteryMetrics) -> String? {
        let state: String? = if battery.isCharging == true {
            String(localized: "Charging", comment: "Battery state.")
        } else if battery.isOnACPower == true {
            battery.isFullyCharged == true
                ? String(localized: "Charged", comment: "Battery state.")
                : String(localized: "Plugged in", comment: "Battery state: on power, not charging.")
        } else if battery.isOnACPower == false {
            String(localized: "On battery", comment: "Battery state.")
        } else {
            nil
        }
        return Format.join(battery.percent.map { Format.percent(Double($0)) }, state)
    }

    private static func time(_ battery: BatteryMetrics) -> String? {
        if battery.isCharging == true, let minutes = battery.minutesToFull, minutes > 0 {
            String(localized: "\(Format.duration(Double(minutes) * 60)) to full", comment: "Battery row: time until fully charged.")
        } else if battery.isOnACPower == false, let minutes = battery.minutesToEmpty {
            String(localized: "\(Format.duration(Double(minutes) * 60)) left", comment: "Battery row: time left on battery.")
        } else {
            nil
        }
    }

    private static func temperature(_ battery: BatteryMetrics) -> String? {
        battery.temperatureCelsius.map {
            Measurement(value: $0, unit: UnitTemperature.celsius).formatted(
                .measurement(width: .abbreviated, usage: .asProvided,
                             numberFormatStyle: .number.precision(.fractionLength(0))))
        }
    }

    private static func describe(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: String(localized: "Normal pressure", comment: "Memory pressure level.")
        case .warning: String(localized: "Elevated pressure", comment: "Memory pressure level.")
        case .critical: String(localized: "High pressure", comment: "Memory pressure level.")
        }
    }

    private static func describe(_ thermal: ThermalState) -> String {
        switch thermal {
        case .nominal: String(localized: "Normal temperature", comment: "Thermal state.")
        case .fair: String(localized: "Warm", comment: "Thermal state: slightly elevated.")
        case .serious: String(localized: "Hot, throttled", comment: "Thermal state: macOS slows the Mac down.")
        case .critical: String(localized: "Very hot, throttled", comment: "Thermal state: macOS slows the Mac down a lot.")
        }
    }
}

/// A thin bar: grey while all is well, yellow or red when a finding says otherwise. Not the
/// accent colour, which can itself be yellow or red.
struct MeterBar: View {
    let meter: Meter?

    var body: some View {
        Capsule()
            .fill(meter == nil ? AnyShapeStyle(.clear) : AnyShapeStyle(.quaternary))
            .overlay(alignment: .leading) {
                if let meter {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(meter.level == .ok ? Color.secondary : meter.level.color)
                            .frame(width: max(proxy.size.height, proxy.size.width * meter.fraction))
                    }
                }
            }
            .frame(width: 64, height: 6)
            .accessibilityHidden(true)
    }
}
