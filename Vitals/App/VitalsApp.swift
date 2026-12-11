import AppKit
import SwiftUI
import VitalsCore

/// Menu bar only app (`LSUIElement`): no Dock icon. Its one window, the details, opens on request.
@main
struct VitalsApp: App {
    @State private var monitor: Monitor
    @State private var notifier: Notifier
    @State private var loginItem = LoginItem()

    init() {
        // Sample from launch, not from the first popover open, so data is ready when it opens.
        let monitor = Self.makeMonitor()
        monitor.start()
        _monitor = State(initialValue: monitor)
        _notifier = State(initialValue: Notifier(monitor: monitor))
        #if DEBUG
        Self.openPopoverIfRequested()
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(monitor: monitor, loginItem: loginItem)
        } label: {
            StatusIcon(level: monitor.overview?.level)
                #if DEBUG
                .modifier(OpenDetailsIfRequested())
                #endif
        }
        .menuBarExtraStyle(.window)

        Window(Text("Vitals Details", comment: "Title of the details window."), id: DetailsView.windowID) {
            DetailsView(monitor: monitor)
        }
        .defaultSize(width: 720, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }

    private static func makeMonitor() -> Monitor {
        #if DEBUG
        // `-VitalsReplay <window.json>` shows a recorded window, such as a diagnosis fixture,
        // instead of this Mac. `-VitalsHistory <folder>` shows history from there. Debug builds only.
        if let path = UserDefaults.standard.string(forKey: "VitalsReplay") {
            do {
                let history = UserDefaults.standard.string(forKey: "VitalsHistory").map { HistoryStore(folder: URL(filePath: $0)) }
                return try Monitor(replayingContentsOf: URL(filePath: path), history: history)
            } catch {
                print("Vitals cannot replay \(path): \(error)")
            }
        }
        #endif
        return Monitor(diagnosisLog: DiagnosisLog(), history: HistoryStore())
    }

    #if DEBUG
    /// `-VitalsOpenPopover YES` opens the popover a moment after launch, so screenshots need no
    /// click on the menu bar. Debug builds only.
    private static func openPopoverIfRequested() {
        guard UserDefaults.standard.bool(forKey: "VitalsOpenPopover") else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            StatusItem.openPopover()
        }
    }
    #endif
}

#if DEBUG
/// `-VitalsOpenDetails YES` opens the details window at launch, for screenshots; `-VitalsDetailsTab now`
/// picks its second tab. Debug builds only.
private struct OpenDetailsIfRequested: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            guard UserDefaults.standard.bool(forKey: "VitalsOpenDetails") else { return }
            openWindow(id: DetailsView.windowID)
        }
    }
}
#endif
