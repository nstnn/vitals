import Darwin

/// Reads a process's arguments and working directory. Works only for the user's own processes.
///
/// The environment is never read: it often holds tokens and passwords.
struct CommandLineCollector {
    /// Sized to `kern.argmax` on first use and reused, since one read can need all of it.
    private var buffer: [UInt8] = []

    mutating func arguments(pid: Int32) -> [String]? {
        if buffer.isEmpty {
            buffer = [UInt8](repeating: 0, count: Int(Sysctl.integer("kern.argmax") ?? 1 << 20))
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        let result = buffer.withUnsafeMutableBytes {
            sysctl(&mib, UInt32(mib.count), $0.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }
        return Self.parseArguments(buffer[..<size])
    }

    /// Parses a `KERN_PROCARGS2` buffer: `argc` (Int32), the executable path, NUL padding,
    /// then `argc` NUL-terminated arguments, then the environment, which is ignored.
    static func parseArguments(_ bytes: ArraySlice<UInt8>) -> [String]? {
        guard bytes.count >= 4 else { return nil }
        let argc = bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc >= 0 else { return nil }

        var index = bytes.startIndex + 4
        while index < bytes.endIndex, bytes[index] != 0 { index += 1 } // executable path
        while index < bytes.endIndex, bytes[index] == 0 { index += 1 } // padding

        var arguments: [String] = []
        while arguments.count < Int(argc), index < bytes.endIndex {
            let end = bytes[index...].firstIndex(of: 0) ?? bytes.endIndex
            arguments.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end + 1
        }
        return arguments
    }

    static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = string(fromCString: info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }
}
