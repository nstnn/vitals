import AppKit
import SwiftUI
import VitalsCore

/// The groups worth a look. A row expands to explain the group and list its processes.
struct ResourceUsersView: View {
    let users: [ResourceUser]
    @Binding var expanded: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionHeader(title: "Using resources")
            ForEach(users) { user in
                ResourceUserRow(user: user, isExpanded: Binding(
                    get: { expanded.contains(user.id) },
                    set: { if $0 { expanded.insert(user.id) } else { expanded.remove(user.id) } }))
            }
        }
    }
}

struct ResourceUserRow: View {
    let user: ResourceUser
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                summary
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? Text("Hides the processes") : Text("Shows the processes"))
            if isExpanded {
                ResourceUserDetails(user: user)
                    .padding(.leading, 38)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(isExpanded ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
    }

    private var summary: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 8)
            GroupIcon(group: user.group)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: Wording.title(user.group))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 0) {
                    if let finding = user.findings.first, let note = Wording.note(finding.kind) {
                        Text(verbatim: note)
                            .foregroundStyle(finding.level.textColor)
                            .fontWeight(.medium)
                        Text(verbatim: " · ")
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: Wording.subtitle(user))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(verbatim: Self.memory(user.group))
                if let cpu = user.group.cpuPercent, cpu >= 1 {
                    Text(verbatim: Format.cpu(cpu))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .fixedSize()
        }
        .contentShape(.rect)
    }

    /// Memory of a group; marked as a lower bound when macOS hides part of it.
    static func memory(_ group: ProcessGroup) -> String {
        let memory = Format.memory(group.memoryBytes)
        guard group.memoryIsLowerBound else { return memory }
        return String(localized: "≥ \(memory)", comment: "Memory that is at least this much: macOS hides part of it.")
    }
}

/// What the group is, where it runs, and its largest processes.
struct ResourceUserDetails: View {
    let user: ResourceUser
    private let shown = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: Wording.explanation(user.group))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let folder = user.group.workingDirectory {
                Label {
                    Text(verbatim: (folder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "folder")
                }
                .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                GridRow {
                    Text("Process")
                    Text("PID")
                    Text("Memory").gridColumnAlignment(.trailing)
                    Text("CPU").gridColumnAlignment(.trailing)
                }
                .foregroundStyle(.tertiary)
                ForEach(user.processes.prefix(shown)) { process in
                    GridRow {
                        Text(verbatim: process.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(verbatim: String(process.pid))
                            .foregroundStyle(.secondary)
                        Text(verbatim: Self.memory(process))
                        Text(verbatim: process.cpuPercent.map(Format.percent) ?? "—")
                    }
                }
            }
            .monospacedDigit()
            if user.processes.count > shown {
                Text("and \(user.processes.count - shown) more", comment: "Under a process list: how many processes are not shown.")
                    .foregroundStyle(.secondary)
            }
            if user.group.memoryIsLowerBound {
                Text("macOS shows only part of the memory of its own processes, so the total is at least this much.",
                     comment: "Note under a group whose memory is a lower bound.")
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
    }

    private static func memory(_ process: ProcessSample) -> String {
        if let footprint = process.footprintBytes { return Format.memory(footprint) }
        guard let resident = process.residentBytes else { return "—" }
        return String(localized: "≥ \(Format.memory(resident))", comment: "Memory that is at least this much: macOS hides part of it.")
    }
}

/// An app's icon, or a symbol for the kind of group.
struct GroupIcon: View {
    let group: ProcessGroup

    var body: some View {
        Group {
            if let path = group.appBundlePath {
                Image(nsImage: AppIcons.icon(for: path))
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: group.symbolName)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// App icons by bundle path, kept for the app's lifetime: a dozen apps at most.
enum AppIcons {
    private static var icons: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }
}

/// A small, uppercase section title.
struct SectionHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}
