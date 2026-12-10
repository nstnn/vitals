import Darwin
import Foundation

/// Lists every process with the statistics an unprivileged app may read.
///
/// The process table (`sysctl KERN_PROC_ALL`) is readable for all processes and gives the parent,
/// owner, short name and start time. The executable path is readable for all but `kernel_task`.
/// Footprint and CPU time (`proc_pid_rusage`) are readable only for the user's own processes.
struct ProcessCollector {
    private var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))

    /// Returns live processes without `cpuPercent`, which needs a previous scan. Skips zombies.
    mutating func scan() -> [ProcessSample] {
        Self.processTable().compactMap { entry in
            let pid = entry.kp_proc.p_pid
            guard entry.kp_proc.p_stat != SZOMB else { return nil }
            let start = entry.kp_proc.p_un.__p_starttime
            var sample = ProcessSample(
                pid: pid,
                parentPID: entry.kp_eproc.e_ppid,
                userID: entry.kp_eproc.e_ucred.cr_uid,
                command: string(fromCString: entry.kp_proc.p_comm),
                executablePath: executablePath(pid: pid),
                startTime: Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
            )
            if let usage = Self.resourceUsage(pid: pid) {
                sample.footprintBytes = usage.ri_phys_footprint
                sample.residentBytes = usage.ri_resident_size
                sample.cpuTimeSeconds = Double(usage.ri_user_time &+ usage.ri_system_time) * Self.secondsPerTick
            }
            return sample
        }
    }

    private mutating func executablePath(pid: Int32) -> String? {
        let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard length > 0 else { return nil }
        return pathBuffer.withUnsafeBufferPointer { buffer in
            String(decoding: UnsafeRawBufferPointer(start: buffer.baseAddress, count: Int(length)), as: UTF8.self)
        }
    }

    private static func resourceUsage(pid: Int32) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return result == 0 ? info : nil
    }

    /// The kernel process table. Retries when processes appear between sizing and reading it.
    private static func processTable() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return [] }
            var table = [kinfo_proc](repeating: kinfo_proc(), count: (size + size / 8) / stride + 1)
            var bytes = table.count * stride
            let result = table.withUnsafeMutableBytes {
                sysctl(&mib, UInt32(mib.count), $0.baseAddress, &bytes, nil, 0)
            }
            if result == 0 { return Array(table.prefix(bytes / stride)) }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }

    /// `rusage_info` CPU times are Mach absolute time units, not nanoseconds, on Apple silicon.
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return 1e-9 }
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()
}

/// Decodes a fixed-size, NUL-terminated C string field such as `p_comm`.
func string<T>(fromCString field: T) -> String {
    withUnsafeBytes(of: field) { bytes in
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
