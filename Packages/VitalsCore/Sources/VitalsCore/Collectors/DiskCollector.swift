import Foundation

/// Reads the startup volume's capacity.
///
/// Slow: the available capacity for important usage takes about 8 ms, because macOS works out
/// how much purgeable space it could free. Read it rarely.
enum DiskCollector {
    static func read(volume: URL = URL(filePath: "/")) -> DiskMetrics? {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ]
        guard let values = try? volume.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0
        else { return nil }
        return DiskMetrics(
            totalBytes: UInt64(total),
            availableBytes: values.volumeAvailableCapacityForImportantUsage.flatMap(UInt64.init(exactly:)),
            freeBytes: values.volumeAvailableCapacity.flatMap(UInt64.init(exactly:))
        )
    }
}
