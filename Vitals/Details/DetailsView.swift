import SwiftUI
import VitalsCore

/// The details window: what happened earlier, and every group that runs now. The popover stays
/// the place for the verdict.
struct DetailsView: View {
    static let windowID = "details"

    enum Tab: String {
        case history, now
    }

    let monitor: Monitor
    @State private var tab = Self.initialTab

    var body: some View {
        Group {
            switch tab {
            case .history: HistoryView(monitor: monitor)
            case .now: EveryGroupView(monitor: monitor)
            }
        }
        .frame(minWidth: 560, minHeight: 480)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(selection: $tab) {
                    Text("History", comment: "Details window tab: charts and past problems.").tag(Tab.history)
                    Text("Right Now", comment: "Details window tab: every running group.").tag(Tab.now)
                } label: {
                    Text("View", comment: "Label of the details window's tab picker, for VoiceOver.")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private static var initialTab: Tab {
        #if DEBUG
        UserDefaults.standard.string(forKey: "VitalsDetailsTab").flatMap(Tab.init) ?? .history
        #else
        .history
        #endif
    }
}
