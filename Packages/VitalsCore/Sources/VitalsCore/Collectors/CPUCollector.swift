import Darwin
import Foundation

/// Cumulative CPU ticks of all cores together, since boot. The counters are 32-bit and wrap.
struct CPUTicks: Sendable, Hashable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32
}

/// Reads whole-machine CPU ticks and the load average.
enum CPUCollector {
    static func ticks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(machHost, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks // Indexed by CPU_STATE_USER, _SYSTEM, _IDLE, _NICE.
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    static func loadAverage() -> LoadAverage? {
        var values = [Double](repeating: 0, count: 3)
        guard getloadavg(&values, 3) == 3 else { return nil }
        return LoadAverage(oneMinute: values[0], fiveMinutes: values[1], fifteenMinutes: values[2])
    }

    static var logicalCores: Int { ProcessInfo.processInfo.activeProcessorCount }

    /// Builds metrics from two tick readings. Nice time counts as user time, as in `top`.
    static func metrics(previous: CPUTicks?, current: CPUTicks?, logicalCores: Int, loadAverage: LoadAverage?) -> CPUMetrics {
        var metrics = CPUMetrics(logicalCores: logicalCores, loadAverage: loadAverage)
        guard let previous, let current else { return metrics }
        // Wrapping subtraction keeps the delta right across a counter wrap.
        let user = Double(current.user &- previous.user) + Double(current.nice &- previous.nice)
        let system = Double(current.system &- previous.system)
        let idle = Double(current.idle &- previous.idle)
        let total = user + system + idle
        guard total > 0 else { return metrics }
        metrics.userPercent = user / total * 100
        metrics.systemPercent = system / total * 100
        metrics.idlePercent = idle / total * 100
        return metrics
    }
}
