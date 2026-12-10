import Foundation

/// Everything Vitals knows about the Mac at one moment.
///
/// Collectors fill it without judgement; the classifier and diagnosis read it.
/// A metric that could not be read is `nil`, never a made-up zero.
public struct Snapshot: Codable, Sendable, Hashable {
    public var date: Date
    public var memory: MemoryMetrics?
    public var cpu: CPUMetrics?
    public var disk: DiskMetrics?
    public var thermal: ThermalState?
    /// `nil` on a Mac without a battery, or when the battery could not be read.
    public var battery: BatteryMetrics?
    /// Every live process from the latest process scan, unordered. Processes are scanned less
    /// often than the global metrics, so this can be a few seconds older than `date`.
    /// Empty when processes are not scanned at all.
    public var processes: [ProcessSample]

    public init(
        date: Date,
        memory: MemoryMetrics? = nil,
        cpu: CPUMetrics? = nil,
        disk: DiskMetrics? = nil,
        thermal: ThermalState? = nil,
        battery: BatteryMetrics? = nil,
        processes: [ProcessSample] = []
    ) {
        self.date = date
        self.memory = memory
        self.cpu = cpu
        self.disk = disk
        self.thermal = thermal
        self.battery = battery
        self.processes = processes
    }
}

extension Snapshot {
    /// JSON encoder for snapshots and fixtures: sorted keys, ISO 8601 dates with milliseconds.
    public static func jsonEncoder(pretty: Bool = true) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(iso8601))
        }
        return encoder
    }

    /// JSON decoder matching ``jsonEncoder(pretty:)``. Also accepts dates without fractional seconds,
    /// so hand-written fixtures can use plain `2026-12-09T10:00:00Z`.
    public static func jsonDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = (try? iso8601.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected an ISO 8601 date, got \(text)")
        }
        return decoder
    }

    private static let iso8601 = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
