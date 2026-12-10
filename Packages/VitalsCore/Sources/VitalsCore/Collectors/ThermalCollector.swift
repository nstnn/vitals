import Foundation

/// Reads the thermal state macOS reports to apps.
enum ThermalCollector {
    static func read() -> ThermalState {
        ThermalState(ProcessInfo.processInfo.thermalState)
    }
}

extension ThermalState {
    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }
}
