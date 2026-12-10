import AppKit
import SwiftUI
import VitalsCore

/// Menu bar only app (`LSUIElement`): no Dock icon, no main window.
@main
struct VitalsApp: App {
    @State private var monitor: Monitor

    init() {
        // Sample from launch, not from the first popover open, so data is ready when it opens.
        let monitor = Self.makeMonitor()
        monitor.start()
        _monitor = State(initialValue: monitor)
        #if DEBUG
        Self.openPopoverIfRequested()
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(monitor: monitor)
        } label: {
            StatusIcon(level: monitor.overview?.level)
        }
        .menuBarExtraStyle(.window)
    }

    private static func makeMonitor() -> Monitor {
        #if DEBUG
        // `-VitalsReplay <window.json>` shows a recorded window, such as a diagnosis fixture,
        // instead of this Mac. Debug builds only.
        if let path = UserDefaults.standard.string(forKey: "VitalsReplay") {
            do {
                return try Monitor(replayingContentsOf: URL(filePath: path))
            } catch {
                print("Vitals cannot replay \(path): \(error)")
            }
        }
        #endif
        return Monitor()
    }

    #if DEBUG
    /// `-VitalsOpenPopover YES` opens the popover a moment after launch, so screenshots need no
    /// click on the menu bar. Debug builds only.
    private static func openPopoverIfRequested() {
        guard UserDefaults.standard.bool(forKey: "VitalsOpenPopover") else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if let button = NSApp.windows.lazy.compactMap({ statusButton(in: $0.contentView) }).first {
                button.performClick(nil)
            } else {
                print("Vitals found no status item to open.")
            }
        }
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
    }
    #endif
}
