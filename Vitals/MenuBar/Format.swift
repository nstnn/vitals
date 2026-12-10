import Foundation

/// Number formats for the popover. Numbers follow the user's region; words come from the
/// String Catalog.
enum Format {
    static func memory(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .memory))
    }

    static func file(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }

    /// `value` is 0–100, or more for CPU use over several cores.
    static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    /// CPU use where 100 is one full core: "180% CPU".
    static func cpu(_ percent: Double) -> String {
        String(localized: "\(Format.percent(percent)) CPU", comment: "CPU use of a process or group; 100% is one full core.")
    }

    /// "45s", "6m", "3h 22m", "2d 4h".
    static func duration(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(max(0, seconds))
        if seconds < 60 {
            return duration.formatted(.units(allowed: [.seconds], width: .narrow))
        }
        return duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    /// The parts that are present, joined with " · ".
    static func join(_ parts: [String?]) -> String? {
        let present = parts.compactMap(\.self).filter { !$0.isEmpty }
        return present.isEmpty ? nil : present.joined(separator: " · ")
    }

    static func join(_ parts: String?...) -> String? {
        join(parts)
    }
}
