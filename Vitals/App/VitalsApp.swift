import SwiftUI
import VitalsCore

/// Menu bar only app (`LSUIElement`): no Dock icon, no main window.
@main
struct VitalsApp: App {
    @State private var monitor: Monitor

    init() {
        // Sample from launch, not from the first popover open, so data is ready when it opens.
        let monitor = Monitor()
        monitor.start()
        _monitor = State(initialValue: monitor)
    }

    var body: some Scene {
        MenuBarExtra("Vitals", systemImage: "waveform.path.ecg") {
            PopoverView(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}
