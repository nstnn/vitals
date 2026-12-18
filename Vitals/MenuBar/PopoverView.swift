import AppKit
import SwiftUI
import VitalsCore

/// Popover shown from the menu bar icon: the verdict, the key metrics, the groups using
/// resources, and the other warnings.
struct PopoverView: View {
    let monitor: Monitor
    let loginItem: LoginItem
    /// Off while the popover is closed. It then keeps `lastShown` instead of following the monitor.
    @State private var isOpen = true
    @State private var lastShown: Monitor.Shown?
    @State private var expanded: Set<String> = []
    /// The Stop or Quit the user is asked to confirm.
    @State private var pending: PendingAction?
    /// The scrolling part's natural height. A scroll view has no height of its own, so the
    /// popover would collapse it; it gets its content's height, up to `maxScrollHeight`.
    @State private var contentHeight: CGFloat = 0
    private let maxScrollHeight: CGFloat = 600

    var body: some View {
        let shown = isOpen ? monitor.shown : lastShown
        VStack(alignment: .leading, spacing: 0) {
            if let overview = shown?.overview, let snapshot = shown?.snapshot {
                VerdictView(overview: overview)
                    .padding(16)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            MetricsView(snapshot: snapshot, overview: overview)
                                .padding(.horizontal, 6)
                            if !overview.resourceUsers.isEmpty {
                                ResourceUsersView(
                                    users: overview.resourceUsers, actions: monitor.actions,
                                    expanded: $expanded, pending: $pending)
                            }
                            if !overview.warnings.isEmpty {
                                WarningsView(overview: overview)
                            }
                        }
                        .padding(10)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .overlayScroller()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(contentHeight, maxScrollHeight))
                    .onChange(of: pending) { _, pending in
                        guard let id = pending?.groupID else { return }
                        // A question on a low row would open below the visible part. Wait for the
                        // row to finish expanding, then bring its end, with the buttons, into view.
                        Task {
                            try? await Task.sleep(for: .milliseconds(250))
                            withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) }
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking your Mac…", comment: "Shown until the first measurement is ready.")
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            Divider()
            FooterView(monitor: monitor, loginItem: loginItem, date: shown?.snapshot.date, isOpen: isOpen)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 380)
        .onAppear {
            isOpen = true
            monitor.viewers.insert(.popover)
            monitor.refresh()
            loginItem.refresh()
            #if DEBUG
            // `-VitalsExpandRows <n>` expands the first n rows, for screenshots. Debug builds only.
            let rows = UserDefaults.standard.integer(forKey: "VitalsExpandRows")
            expanded.formUnion(monitor.overview?.resourceUsers.prefix(rows).map(\.id) ?? [])
            // `-VitalsConfirmRow <n>` asks to confirm row n's action, as its button does. It only
            // shows the question. Debug builds only.
            let confirm = UserDefaults.standard.integer(forKey: "VitalsConfirmRow")
            if confirm > 0, let user = monitor.overview?.resourceUsers.dropFirst(confirm - 1).first,
               let action = user.action {
                expanded.insert(user.id)
                pending = PendingAction(groupID: user.id, action: action, force: false)
            }
            #endif
        }
        .onDisappear {
            lastShown = monitor.shown
            isOpen = false
            monitor.viewers.remove(.popover)
            // A question or outcome from an earlier look would be out of date next time.
            pending = nil
            monitor.actions.dismissFinished()
        }
    }
}

/// The headline: one sentence and its cause, or "All good".
struct VerdictView: View {
    let overview: Overview

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: overview.level.symbolName)
                .font(.title2)
                .foregroundStyle(overview.level.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: overview.headline.map(Wording.title) ?? Wording.allGood)
                    .font(.title3.weight(.semibold))
                Text(verbatim: overview.headline.map { Wording.detail($0, groups: overview.groups(of: $0)) }
                    ?? Wording.nothingWrong)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every shown finding after the headline.
struct WarningsView: View {
    let overview: Overview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Other issues")
            ForEach(overview.warnings) { finding in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: finding.level.symbolName)
                        .foregroundStyle(finding.level.color)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: Wording.title(finding))
                        Text(verbatim: Wording.detail(finding, groups: overview.groups(of: finding)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// When the data was measured, the details window, the settings menu, and Quit.
struct FooterView: View {
    let monitor: Monitor
    let loginItem: LoginItem
    let date: Date?
    let isOpen: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack {
            if let date, isOpen {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: Self.updated(date, now: context.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                openWindow(id: DetailsView.windowID)
                // A menu bar app is not active on its own, and its window would open behind others.
                NSApp.activate()
            } label: {
                Text("Details", comment: "Popover footer button: open the window with the history and every process group.")
            }
            SettingsMenu(monitor: monitor, loginItem: loginItem)
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text(verbatim: Wording.button(.quit))
            }
            .keyboardShortcut("q")
        }
    }

    /// Samples arrive every few seconds, so anything under 5 s reads as "just now".
    static func updated(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 5 {
            return String(localized: "Updated just now", comment: "Popover footer: the data is current.")
        }
        let relative = date.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return String(localized: "Updated \(relative)",
                      comment: "Popover footer: when the data was measured. Example: Updated 2 minutes ago.")
    }
}

/// The ⚙ menu: launch at login and the action log. Holding Option turns Show Action Log into
/// Save Recording, which saves the recent measurements and the verdict, so a wrong verdict can
/// become a test.
struct SettingsMenu: View {
    let monitor: Monitor
    let loginItem: LoginItem

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.setEnabled($0) })) {
                Text("Launch at Login", comment: "Settings menu: start Vitals when you log in.")
            }
            if loginItem.needsApproval {
                Button {
                    loginItem.openSystemSettings()
                } label: {
                    Text("Allow in Login Items…", comment: "Settings menu: macOS waits for the user to allow Vitals to start at login.")
                }
            }
            Divider()
            Button {
                NSWorkspace.shared.open(ActionLog.defaultURL)
            } label: {
                Text("Show Action Log", comment: "Settings menu: open the list of processes Vitals stopped and apps it quit.")
            }
            .disabled(!FileManager.default.fileExists(atPath: ActionLog.defaultURL.path))
            .modifierKeyAlternate(.option) {
                Button {
                    saveRecording()
                } label: {
                    Text("Save Recording", comment: "Settings menu, shown while Option is held: save the last minutes of measurements and the verdict shown, to report a wrong verdict.")
                }
            }
        } label: {
            Image(systemName: "gearshape")
                .accessibilityLabel(Text("Settings", comment: "The settings menu button in the popover footer."))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// Writes the recording off the main thread, then shows its folder in Finder.
    private func saveRecording() {
        guard let recording = monitor.recording() else { return }
        Task {
            do {
                let folder = try await Task.detached { try recording.write() }.value
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Vitals could not save the recording.",
                                           comment: "Alert title when Save Recording fails. The error follows.")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}

#Preview {
    PopoverView(monitor: Monitor(), loginItem: LoginItem())
}
