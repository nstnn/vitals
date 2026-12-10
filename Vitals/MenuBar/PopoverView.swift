import AppKit
import SwiftUI

/// Popover shown from the menu bar icon. Placeholder until the collectors exist.
struct PopoverView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "Vitals")
                .font(.headline)
            Text("No data yet.")
                .foregroundStyle(.secondary)
            Divider()
            HStack {
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 380)
    }
}

#Preview {
    PopoverView()
}
