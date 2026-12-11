import Observation
import UserNotifications
import VitalsCore

/// Posts a notification when the Mac turns red; ``AlertPolicy`` decides when. Clicking the
/// notification opens the popover.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let monitor: Monitor
    private var policy: AlertPolicy
    private let center = UNUserNotificationCenter.current()

    init(monitor: Monitor) {
        self.monitor = monitor
        policy = AlertPolicy(monitor.thresholds)
        super.init()
        center.delegate = self
        // Ask at launch rather than at the first red moment, which the question would delay.
        Task { await authorize() }
        observe()
    }

    /// Checks every diagnosis the monitor publishes.
    private func observe() {
        withObservationTracking {
            check(monitor.diagnosis)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func check(_ diagnosis: Diagnosis) {
        guard let finding = policy.update(diagnosis) else { return }
        let content = UNMutableNotificationContent()
        content.title = Wording.title(finding)
        content.body = Wording.detail(finding, groups: monitor.overview?.groups(of: finding) ?? [])
        content.sound = .default
        // One identifier, so a new alert replaces the previous one in Notification Center.
        let request = UNNotificationRequest(identifier: "critical", content: content, trigger: nil)
        Task {
            guard await authorize() else { return }
            do {
                try await center.add(request)
            } catch {
                print("Vitals could not post a notification: \(error)")
            }
        }
    }

    /// Asks once; later calls return the user's answer without asking again.
    @discardableResult
    private func authorize() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            print("Vitals may not post notifications: \(error)")
            return false
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Shows the banner even while the popover is open and Vitals is the active app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await MainActor.run {
            if !monitor.viewers.contains(.popover) { StatusItem.openPopover() }
        }
    }
}
