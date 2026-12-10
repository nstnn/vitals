import SwiftUI
import VitalsCore

/// Menu bar only app (`LSUIElement`): no Dock icon, no main window.
@main
struct VitalsApp: App {
    var body: some Scene {
        MenuBarExtra("Vitals", systemImage: "waveform.path.ecg") {
            PopoverView()
        }
        .menuBarExtraStyle(.window)
    }
}
