import Darwin
import Foundation

/// A live process as the kernel reports it right now. Used to check that a pid still names the
/// process a snapshot saw: once a process exits, macOS can give its pid to a new one.
struct ProcessIdentity: Sendable, Hashable {
    var startTime: Date
    var userID: UInt32
    /// Exited, waiting for its parent to collect its status. It no longer runs.
    var isZombie: Bool

    /// `nil` when no process has this pid.
    static func read(pid: Int32) -> ProcessIdentity? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return ProcessIdentity(
            startTime: Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000),
            userID: info.kp_eproc.e_ucred.cr_uid,
            isZombie: info.kp_proc.p_stat == SZOMB)
    }

    /// Whether `pid` still runs the process `sample` describes.
    static func isRunning(_ sample: ProcessSample) -> Bool {
        read(pid: sample.pid)?.matches(sample) == true
    }

    func matches(_ sample: ProcessSample) -> Bool {
        !isZombie && userID == sample.userID && abs(startTime.timeIntervalSince(sample.startTime)) < 0.001
    }
}
