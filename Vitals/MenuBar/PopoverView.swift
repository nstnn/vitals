import AppKit
import SwiftUI
import VitalsCore

/// Popover shown from the menu bar icon: a plain readout of the latest snapshot.
struct PopoverView: View {
    let monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "Vitals")
                .font(.headline)
            if let snapshot = monitor.snapshot {
                MetricsView(snapshot: snapshot)
            } else {
                Text("Collecting…")
                    .foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if let date = monitor.snapshot?.date {
                    Text("Updated \(date, style: .time)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 380)
        .onAppear { monitor.refresh() }
    }
}

#Preview {
    PopoverView(monitor: Monitor())
}
