import Foundation

/// Decides when the Mac turning red deserves a notification: when the shown level rises to
/// critical, and no notification was posted within ``Thresholds/alertInterval``.
///
/// It reads the steadied diagnosis, so hysteresis already keeps a brief spike from notifying.
/// Staying red, or a red cause changing to another, does not notify again.
public struct AlertPolicy: Sendable {
    public var interval: TimeInterval
    private var previousLevel: Level = .ok
    private var lastAlert: Date?

    public init(_ thresholds: Thresholds = .default) {
        interval = thresholds.alertInterval
    }

    /// Takes the next shown diagnosis; returns the finding to announce, if any.
    public mutating func update(_ diagnosis: Diagnosis) -> Finding? {
        defer { previousLevel = diagnosis.level }
        guard diagnosis.level == .critical, previousLevel != .critical, let headline = diagnosis.headline else {
            return nil
        }
        if let lastAlert, diagnosis.date.timeIntervalSince(lastAlert) < interval { return nil }
        lastAlert = diagnosis.date
        return headline
    }
}
