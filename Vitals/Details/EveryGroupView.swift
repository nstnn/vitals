import SwiftUI
import VitalsCore

/// Every running group, with the popover's rows and actions. Small groups hide until asked for.
struct EveryGroupView: View {
    let monitor: Monitor
    /// Off while the window is closed. The list then keeps `lastShown` instead of following the monitor.
    @State private var isOpen = true
    @State private var lastShown: Monitor.Shown?
    @State private var search = ""
    @State private var showsSmall = false
    @State private var expanded: Set<String> = []
    @State private var pending: PendingAction?

    /// Groups below both, and that no finding names, are small.
    private let smallMemory: UInt64 = 50 << 20
    private let smallCPU: Double = 1

    var body: some View {
        let users = everyUser.filter(matchesSearch)
        let shown = showsSmall || !search.isEmpty ? users : users.filter { !isSmall($0) }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if shown.isEmpty, !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ResourceUsersView(
                            title: "Largest first", users: shown, actions: monitor.actions,
                            expanded: $expanded, pending: $pending, isLazy: true)
                    }
                    if shown.count < users.count {
                        Button {
                            showsSmall = true
                        } label: {
                            Text("Show \(users.count - shown.count) small groups",
                                 comment: "Button under the list of groups: also list those that use little memory and CPU.")
                        }
                        .buttonStyle(.link)
                        .padding(.horizontal, 6)
                    }
                }
                .padding(16)
            }
            .onChange(of: pending) { _, pending in
                guard let id = pending?.groupID else { return }
                // As in the popover: bring a low row's question into view once it has expanded.
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
                }
            }
        }
        .searchable(text: $search, prompt: Text("Name, folder or PID", comment: "Search field over the list of groups."))
        .onAppear {
            isOpen = true
            monitor.viewers.insert(.window)
            monitor.refresh()
        }
        .onDisappear {
            lastShown = monitor.shown
            isOpen = false
            monitor.viewers.remove(.window)
        }
    }

    private var everyUser: [ResourceUser] {
        guard let shown = isOpen ? monitor.shown : lastShown else { return [] }
        return Overview.everyUser(snapshot: shown.snapshot, classification: shown.classification, diagnosis: shown.diagnosis)
    }

    private func isSmall(_ user: ResourceUser) -> Bool {
        user.findings.isEmpty && user.group.memoryBytes < smallMemory && (user.group.cpuPercent ?? 0) < smallCPU
    }

    private func matchesSearch(_ user: ResourceUser) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return Wording.title(user.group).localizedStandardContains(text)
            || user.group.workingDirectory?.localizedStandardContains(text) == true
            || user.processes.contains { String($0.pid) == text || $0.name.localizedStandardContains(text) }
    }
}
