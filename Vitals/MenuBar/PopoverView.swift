import AppKit
import SwiftUI
import VitalsCore

/// Popover shown from the menu bar icon: the verdict, the key metrics, the groups using
/// resources, and the other warnings.
struct PopoverView: View {
    let monitor: Monitor
    @State private var expanded: Set<String> = []
    /// The scrolling part's natural height. A scroll view has no height of its own, so the
    /// popover would collapse it; it gets its content's height, up to `maxScrollHeight`.
    @State private var contentHeight: CGFloat = 0
    private let maxScrollHeight: CGFloat = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let overview = monitor.overview, let snapshot = monitor.snapshot {
                VerdictView(overview: overview)
                    .padding(16)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        MetricsView(snapshot: snapshot, overview: overview)
                            .padding(.horizontal, 6)
                        if !overview.resourceUsers.isEmpty {
                            ResourceUsersView(users: overview.resourceUsers, expanded: $expanded)
                        }
                        if !overview.warnings.isEmpty {
                            WarningsView(overview: overview)
                        }
                    }
                    .padding(10)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, maxScrollHeight))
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
            FooterView(date: monitor.snapshot?.date)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 380)
        .onAppear {
            monitor.isWatched = true
            monitor.refresh()
            #if DEBUG
            // `-VitalsExpandRows <n>` expands the first n rows, for screenshots. Debug builds only.
            let rows = UserDefaults.standard.integer(forKey: "VitalsExpandRows")
            expanded.formUnion(monitor.overview?.resourceUsers.prefix(rows).map(\.id) ?? [])
            #endif
        }
        .onDisappear { monitor.isWatched = false }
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

/// When the data was measured, and Quit.
struct FooterView: View {
    let date: Date?

    var body: some View {
        HStack {
            if let date {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: Self.updated(date, now: context.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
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

#Preview {
    PopoverView(monitor: Monitor())
}
