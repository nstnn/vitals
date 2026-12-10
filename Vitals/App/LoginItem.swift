import Observation
import ServiceManagement

/// Starts Vitals when the user logs in, through `SMAppService`. macOS lists it under
/// System Settings › General › Login Items, where the user can also turn it off.
@MainActor
@Observable
final class LoginItem {
    private(set) var status: SMAppService.Status = SMAppService.mainApp.status

    /// On, or on but waiting for the user to allow it in System Settings.
    var isEnabled: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    /// Reads the status again: the user can change it in System Settings at any time.
    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("Vitals could not turn launch at login \(enabled ? "on" : "off"): \(error)")
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
