import Foundation
import IOKit
import IOKit.ps

/// Reads the internal battery: charge and state from the power-source API (what `pmset -g batt`
/// shows), temperature and electrical values from the `AppleSmartBattery` registry entry.
enum BatteryCollector {
    static func read() -> BatteryMetrics? {
        guard var metrics = powerSource() else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return metrics }
        defer { IOObjectRelease(service) }
        // One key at a time: copying all of the entry's properties costs about 15 times more.
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        metrics.temperatureCelsius = number(property("Temperature")).map { Double($0) / 100 }
        metrics.voltage = number(property("Voltage")).map { Double($0) / 1000 }
        // InstantAmperage reacts faster; Amperage is a short average. Both are signed mA.
        let milliamps = number(property("InstantAmperage")) ?? number(property("Amperage"))
        metrics.amperage = milliamps.map { Double($0) / 1000 }
        metrics.cycleCount = number(property("CycleCount")).map { Int($0) }
        if metrics.isFullyCharged == nil {
            metrics.isFullyCharged = property("FullyCharged") as? Bool
        }
        return metrics
    }

    /// The internal battery's entry from `IOPSCopyPowerSourcesInfo`, or `nil` without a battery.
    private static func powerSource() -> BatteryMetrics? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
                description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }

            var metrics = BatteryMetrics()
            if let current = description[kIOPSCurrentCapacityKey] as? Int,
               let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                metrics.percent = Int((Double(current) / Double(maximum) * 100).rounded())
            }
            if let state = description[kIOPSPowerSourceStateKey] as? String {
                metrics.isOnACPower = state == kIOPSACPowerValue
            }
            metrics.isCharging = description[kIOPSIsChargingKey] as? Bool
            metrics.isFullyCharged = description[kIOPSIsChargedKey] as? Bool
            // -1 means macOS is still calculating.
            metrics.minutesToEmpty = (description[kIOPSTimeToEmptyKey] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            metrics.minutesToFull = (description[kIOPSTimeToFullChargeKey] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            return metrics
        }
        return nil
    }

    /// The registry can store a negative amperage as a large unsigned number; every value read
    /// here fits in 32 bits, so truncating restores the sign.
    private static func number(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber else { return nil }
        return Int64(Int32(truncatingIfNeeded: number.int64Value))
    }
}
