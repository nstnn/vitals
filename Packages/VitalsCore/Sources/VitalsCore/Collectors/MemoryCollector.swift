import Darwin

/// Reads system memory: page statistics (`vm_stat`), swap (`sysctl vm.swapusage`) and pressure.
enum MemoryCollector {
    static func read() -> MemoryMetrics? {
        guard let total = Sysctl.integer("hw.memsize"), total > 0 else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(machHost, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        guard let stats = vmStatistics() else { return nil }

        let page = UInt64(pageSize)
        func bytes(_ pages: some BinaryInteger) -> UInt64 { UInt64(pages) * page }

        return MemoryMetrics(
            pressure: pressure(),
            availablePercent: Sysctl.integer("kern.memorystatus_level").map { Int($0) },
            totalBytes: UInt64(total),
            freeBytes: bytes(stats.free_count),
            activeBytes: bytes(stats.active_count),
            inactiveBytes: bytes(stats.inactive_count),
            speculativeBytes: bytes(stats.speculative_count),
            wiredBytes: bytes(stats.wire_count),
            purgeableBytes: bytes(stats.purgeable_count),
            fileBackedBytes: bytes(stats.external_page_count),
            anonymousBytes: bytes(stats.internal_page_count),
            compressedBytes: bytes(stats.compressor_page_count),
            swapIns: stats.swapins,
            swapOuts: stats.swapouts,
            swap: swapUsage()
        )
    }

    private static func vmStatistics() -> vm_statistics64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(machHost, HOST_VM_INFO64, $0, &count)
            }
        }
        return result == KERN_SUCCESS ? stats : nil
    }

    private static func swapUsage() -> SwapUsage? {
        guard let usage = Sysctl.value("vm.swapusage", as: xsw_usage.self) else { return nil }
        return SwapUsage(totalBytes: usage.xsu_total, usedBytes: usage.xsu_used)
    }

    static func pressure() -> MemoryPressure? {
        // Values from <sys/event.h>: NOTE_MEMORYSTATUS_PRESSURE_NORMAL, _WARN, _CRITICAL.
        switch Sysctl.integer("kern.memorystatus_vm_pressure_level") {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }
    }
}
