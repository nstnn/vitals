import Darwin

/// Typed reads of `sysctlbyname` values.
enum Sysctl {
    /// Reads a fixed-size value. Returns `nil` if the name is unknown or the size does not match.
    static func value<T: BitwiseCopyable>(_ name: String, as type: T.Type = T.self) -> T? {
        var size = MemoryLayout<T>.size
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard sysctlbyname(name, pointer, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return pointer.load(as: T.self)
    }

    /// Reads an integer stored as either 32 or 64 bits.
    static func integer(_ name: String) -> Int64? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }
        switch size {
        case 4: return value(name, as: Int32.self).map(Int64.init)
        case 8: return value(name, as: Int64.self)
        default: return nil
        }
    }
}

/// The host port, fetched once: each `mach_host_self()` call adds a port reference.
let machHost: mach_port_t = mach_host_self()
