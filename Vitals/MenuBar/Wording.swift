import Foundation
import VitalsCore

/// English sentences for findings and groups. Every word comes from the String Catalog; the
/// values come from `VitalsCore`.
enum Wording {
    // MARK: - Verdict and warnings

    /// The verdict's sentence, or the first line of a warning.
    static func title(_ finding: Finding) -> String {
        switch finding.kind {
        case .memoryExhausted:
            String(localized: "Out of memory, swapping", comment: "Verdict when memory is full and the Mac swaps.")
        case .cpuOverloaded:
            String(localized: "CPU overloaded", comment: "Verdict when the CPU has had no idle time for a while.")
        case .parallelNextBuilds:
            String(localized: "\(finding.count ?? 2) Next.js builds running in parallel",
                   comment: "Warning. The number of builds running at the same time.")
        case .orphanedBuild:
            String(localized: "A build is still running after its session finished",
                   comment: "Warning: a build started by a Claude Code session that is now idle or closed.")
        case .bloatedDevServer:
            if let port = finding.port {
                String(localized: "Dev server :\(String(port)) is bloated",
                       comment: "Warning. The dev server's port, for example: Dev server :3030 is bloated.")
            } else {
                String(localized: "A dev server is bloated", comment: "Warning about a dev server whose port is unknown.")
            }
        case .idleSessions:
            String(localized: "\(finding.count ?? 0) idle Claude sessions",
                   comment: "Warning. The number of Claude Code sessions that have done nothing for a while.")
        case .storageScan:
            String(localized: "System Settings › Storage is scanning",
                   comment: "Warning: the Storage pane of System Settings keeps measuring files.")
        case .spotlightIndexing:
            String(localized: "Spotlight is indexing new files", comment: "Warning: Spotlight keeps indexing.")
        case .cameraInUse:
            String(localized: "Camera in use", comment: "Warning: an app uses the camera.")
        case .diskAlmostFull:
            String(localized: "Disk almost full", comment: "Warning: the startup disk is almost full.")
        case .thermalThrottling:
            String(localized: "Mac is hot and being throttled", comment: "Warning: macOS slows the Mac down to cool it.")
        }
    }

    /// The line under the verdict or a warning: the cause, or what to do.
    static func detail(_ finding: Finding, groups: [ProcessGroup]) -> String {
        let memory = Format.memory(finding.bytes ?? 0)
        let duration = Format.duration(finding.duration ?? 0)
        switch finding.kind {
        case .memoryExhausted:
            guard let cause = cause(groups) else { return quitUnusedApps }
            return String(localized: "Cause: \(cause) · \(memory)",
                          comment: "Under the verdict: what uses the most memory or CPU, then how much. Example: Cause: 3 Next.js builds · 12 GB.")
        case .cpuOverloaded:
            guard let cause = cause(groups) else { return quitUnusedApps }
            return String(localized: "Cause: \(cause) · \(Format.cpu(finding.cpuPercent ?? 0))",
                          comment: "Under the verdict: what uses the most memory or CPU, then how much. Example: Cause: 3 Next.js builds · 12 GB.")
        case .parallelNextBuilds:
            return String(localized: "Together they use \(memory). Run them one at a time.",
                          comment: "Advice under the parallel builds warning. The builds' memory together.")
        case .orphanedBuild:
            guard let build = groups.first else {
                return String(localized: "Running for \(duration) · \(memory)",
                              comment: "Under the warning about a build left running: how long it has run, its memory.")
            }
            return String(localized: "\(title(build)) · running for \(duration) · \(memory)",
                          comment: "Under the warning about a build left running: the build, how long it has run, its memory.")
        case .bloatedDevServer:
            return String(localized: "\(memory) after \(duration). Restart it to free the memory.",
                          comment: "Advice under the dev server warning: its memory, then its uptime.")
        case .idleSessions:
            return String(localized: "They hold \(memory). Close the ones you no longer need.",
                          comment: "Advice under the idle sessions warning. The sessions' memory together.")
        case .storageScan:
            return String(localized: "Quit System Settings to stop it", comment: "Advice under the Storage scan warning.")
        case .spotlightIndexing:
            return String(localized: "It slows the Mac while it works and stops on its own",
                          comment: "Explanation under the Spotlight warning.")
        case .cameraInUse:
            return String(localized: "Quit the app that uses it if you are not in a call",
                          comment: "Advice under the camera warning. Vitals cannot tell which app uses the camera.")
        case .diskAlmostFull:
            return String(localized: "\(Format.file(finding.bytes ?? 0)) free. A full disk also slows swapping.",
                          comment: "Under the disk warning. The free space.")
        case .thermalThrottling:
            return String(localized: "Quit heavy apps or let the Mac cool down", comment: "Advice under the heat warning.")
        }
    }

    static let allGood = String(localized: "All good", comment: "Verdict when nothing is wrong.")
    static let nothingWrong = String(localized: "Nothing is slowing your Mac down", comment: "Under the All good verdict.")

    private static let quitUnusedApps = String(
        localized: "Quit apps you are not using", comment: "Advice when the cause of a memory or CPU problem is unknown.")

    /// The groups behind a finding: one group's title, or how many of one kind.
    static func cause(_ groups: [ProcessGroup]) -> String? {
        cause(titles: groups.map(title), kinds: groups.map(\.kind), count: groups.count)
    }

    /// `titles` and `kinds` may hold only the first few of `count` groups.
    private static func cause(titles: [String], kinds: [ProcessGroup.Kind], count: Int) -> String? {
        guard let first = titles.first, let kind = kinds.first else { return nil }
        if count == 1 { return first }
        if kinds.allSatisfy({ $0 == kind }) { return self.count(count, of: kind) }
        return String(localized: "\(first) and \(count - 1) more",
                      comment: "Cause made of several kinds of groups: the largest, then how many others.")
    }

    /// The line under a past problem: its cause and size, without advice that no longer applies.
    static func pastDetail(_ shown: HistoryFinding) -> String? {
        let finding = shown.finding
        switch finding.kind {
        case .diskAlmostFull:
            return finding.bytes.map {
                String(localized: "\(Format.file($0)) free", comment: "Under a past disk problem: the free space then.")
            }
        case .thermalThrottling:
            return nil
        case .idleSessions, .parallelNextBuilds:
            // The title already counts them.
            return finding.bytes.map(Format.memory)
        default:
            let use = finding.kind == .cpuOverloaded ? finding.cpuPercent.map(Format.cpu) : finding.bytes.map(Format.memory)
            return Format.join(
                cause(titles: shown.groups.map(title), kinds: shown.groups.map(\.kind), count: shown.groupCount), use)
        }
    }

    /// The finding's short note on the rows of the groups it names.
    static func note(_ kind: Finding.Kind) -> String? {
        switch kind {
        case .memoryExhausted: String(localized: "Main memory user", comment: "Row note: a cause of the memory problem.")
        case .cpuOverloaded: String(localized: "Main CPU user", comment: "Row note: a cause of the CPU problem.")
        case .parallelNextBuilds: String(localized: "Parallel build", comment: "Row note: one of several builds at once.")
        case .orphanedBuild: String(localized: "Session finished", comment: "Row note: a build whose Claude Code session is idle or closed.")
        case .bloatedDevServer: String(localized: "Bloated", comment: "Row note: a dev server that grew large over hours.")
        case .idleSessions: String(localized: "Idle", comment: "Row note: a Claude Code session that has done nothing for a while.")
        case .storageScan: String(localized: "Scanning", comment: "Row note: the Storage pane keeps measuring files.")
        case .spotlightIndexing: String(localized: "Indexing", comment: "Row note: Spotlight keeps indexing.")
        case .cameraInUse: String(localized: "Camera on", comment: "Row note: the camera daemons are busy.")
        case .diskAlmostFull, .thermalThrottling: nil
        }
    }

    // MARK: - Groups

    /// The group as the user knows it: "Next.js build · shop", "Brave Browser", "Spotlight". A
    /// Claude Code session goes by its own name when it has one, else by its project folder.
    static func title(_ group: ProcessGroup) -> String {
        var label = group.label
        if let title = group.title { label.name = title }
        return title(label)
    }

    static func title(_ group: GroupLabel) -> String {
        let name = group.name
        switch group.kind {
        case .claudeSession:
            return String(localized: "Claude session · \(name)", comment: "Group title. The session's name, or its project folder.")
        case .nextBuild:
            return String(localized: "Next.js build · \(name)", comment: "Group title. The project folder.")
        case .devServer:
            switch group.devServerTool {
            case .next: return String(localized: "Next.js dev server · \(name)", comment: "Group title. The project folder.")
            case .vite: return String(localized: "Vite dev server · \(name)", comment: "Group title. The project folder.")
            case .webpack: return String(localized: "webpack dev server · \(name)", comment: "Group title. The project folder.")
            case nil: return String(localized: "Dev server · \(name)", comment: "Group title. The project folder.")
            }
        case .jvmBuild:
            switch group.jvmTool {
            case .maven: return String(localized: "Maven build · \(name)", comment: "Group title. The project folder.")
            case .mavenTest: return String(localized: "Maven tests · \(name)", comment: "Group title. The project folder.")
            case .gradle: return String(localized: "Gradle daemon", comment: "Group title: Gradle's background build process.")
            case .gradleTest: return String(localized: "Gradle tests · \(name)", comment: "Group title. The project folder.")
            case nil: return String(localized: "Java build · \(name)", comment: "Group title. The project folder.")
            }
        case .systemService:
            return group.service.map(serviceName) ?? name
        case .app, .other:
            return name
        }
    }

    /// The row's second line: size, age, and who started it.
    static func subtitle(_ user: ResourceUser) -> String {
        let group = user.group
        let up = String(localized: "up \(Format.duration(user.uptime))", comment: "How long a group has run: up 3h 22m.")
        let running = String(localized: "running for \(Format.duration(user.uptime))", comment: "How long a build has run.")
        var parts: [String?]
        switch group.kind {
        case .claudeSession:
            // The folder, when the title is the session's own name.
            parts = [group.title == nil ? nil : group.name, processes(group.processCount), up]
        case .nextBuild: parts = [running]
        case .devServer: parts = [ports(group.listeningPorts), up]
        case .jvmBuild: parts = [group.jvmTool == .gradle ? up : running]
        case .app: parts = [processes(group.processCount)]
        case .systemService: parts = [group.service.map(serviceRole)]
        case .other: parts = [group.processCount > 1 ? processes(group.processCount) : nil, up]
        }
        if let session = user.owningSession {
            parts.append(String(localized: "session \(session.title ?? session.name)",
                                comment: "Which Claude Code session started a build or server. The session's name, or its project folder."))
        } else if group.isLaunchedByClaude && group.kind != .claudeSession {
            parts.append(String(localized: "started by Claude", comment: "A build, server or command the Claude app started."))
        }
        return Format.join(parts) ?? ""
    }

    /// What the group is, shown when its row expands.
    static func explanation(_ group: ProcessGroup) -> String {
        switch group.kind {
        case .claudeSession:
            String(localized: "A Claude Code session with its MCP servers, shells and commands. Builds and dev servers it starts are listed on their own.",
                   comment: "Explains a Claude Code session row.")
        case .nextBuild:
            String(localized: "A Next.js production build. It takes a lot of memory and CPU while it runs and exits when it is done.",
                   comment: "Explains a Next.js build row.")
        case .devServer:
            String(localized: "A development server. It caches compiled pages and grows over hours; restarting it frees that memory.",
                   comment: "Explains a dev server row.")
        case .jvmBuild:
            if group.jvmTool == .gradle {
                String(localized: "Gradle keeps this Java process warm between builds. It quits on its own after a few idle hours.",
                       comment: "Explains a Gradle daemon row.")
            } else {
                String(localized: "A Maven or Gradle build or test run in a Java virtual machine.",
                       comment: "Explains a Maven or Gradle build row.")
            }
        case .app:
            String(localized: "An app together with its helper processes.", comment: "Explains an app row.")
        case .systemService:
            group.service.map(serviceExplanation)
                ?? String(localized: "A part of macOS.", comment: "Explains an unknown system service row.")
        case .other:
            String(localized: "A command or background process that Vitals does not recognize.",
                   comment: "Explains a row of any other process.")
        }
    }

    static func count(_ count: Int, of kind: ProcessGroup.Kind) -> String {
        switch kind {
        case .claudeSession: String(localized: "\(count) Claude sessions", comment: "Several Claude Code sessions.")
        case .nextBuild: String(localized: "\(count) Next.js builds", comment: "Several Next.js builds.")
        case .devServer: String(localized: "\(count) dev servers", comment: "Several dev servers.")
        case .jvmBuild: String(localized: "\(count) Java builds", comment: "Several Maven or Gradle builds.")
        case .app: String(localized: "\(count) apps", comment: "Several apps.")
        case .systemService: String(localized: "\(count) system services", comment: "Several macOS services.")
        case .other: processes(count)
        }
    }

    static func processes(_ count: Int) -> String {
        String(localized: "\(count) processes", comment: "How many processes a group has.")
    }

    private static func ports(_ ports: [UInt16]) -> String? {
        ports.isEmpty ? nil : ports.map { ":\($0)" }.joined(separator: ", ")
    }

    // MARK: - Actions

    /// The row's button.
    static func button(_ action: GroupAction) -> String {
        switch action {
        case .stop: String(localized: "Stop", comment: "Button on a row: stop the group's processes. Asks first.")
        case .quit: String(localized: "Quit", comment: "Button in the footer that quits Vitals, and on a row that quits the app after a confirmation.")
        }
    }

    /// The button that confirms an action, or a forced one.
    static func confirmButton(_ action: GroupAction, force: Bool) -> String {
        switch (action, force) {
        case (.stop, false): button(.stop)
        case (.quit, false): button(.quit)
        case (.stop, true): String(localized: "Force Stop", comment: "Button: end processes at once (SIGKILL).")
        case (.quit, true): String(localized: "Force Quit", comment: "Button: end an app at once, losing unsaved changes.")
        }
    }

    /// The question before an action.
    static func confirmTitle(_ action: GroupAction, _ user: ResourceUser) -> String {
        let name = title(user.group)
        return switch action {
        case .stop: String(localized: "Stop \(name)?", comment: "Confirmation title. The group, such as: Next.js build · shop.")
        case .quit: String(localized: "Quit \(name)?", comment: "Confirmation title. The app's name.")
        }
    }

    /// What the action does, named with the group's process count and memory.
    static func confirmMessage(_ action: GroupAction, _ user: ResourceUser) -> String {
        let group = user.group
        let freed = group.memoryIsLowerBound
            ? String(localized: "at least \(Format.memory(group.memoryBytes))",
                     comment: "Memory an action frees, when macOS hides part of it. Example: at least 1.2 GB.")
            : String(localized: "about \(Format.memory(group.memoryBytes))",
                     comment: "Memory an action frees. Example: about 4.8 GB.")
        switch action {
        case .quit:
            return String(localized: "Asks the app to quit, freeing \(freed). It may ask you to save changes first.",
                          comment: "Confirmation before quitting an app. The memory freed, such as: about 3.2 GB.")
        case .stop:
            var sentences = [
                String(localized: "Asks \(group.processCount) processes to exit.",
                       comment: "Confirmation before stopping a group: its process count."),
                String(localized: "That frees \(freed). Unsaved work is lost.",
                       comment: "Confirmation before stopping a group. The memory freed, such as: about 4.8 GB."),
            ]
            if group.kind == .claudeSession {
                sentences.append(String(localized: "Builds and dev servers it started keep running.",
                                        comment: "Confirmation before stopping a Claude Code session."))
            }
            return sentences.joined(separator: " ")
        }
    }

    /// The question before a forced action, after the normal one left processes running.
    static func forceTitle(_ action: GroupAction, _ user: ResourceUser, survivors: Int) -> String {
        switch action {
        case .stop: String(localized: "Force stop \(survivors) processes?",
                           comment: "Confirmation title before ending processes at once. How many still run.")
        case .quit: String(localized: "Force quit \(title(user.group))?",
                           comment: "Confirmation title before ending an app at once. The app's name.")
        }
    }

    static func forceMessage(_ action: GroupAction) -> String {
        switch action {
        case .stop: String(localized: "They end at once, without a chance to save or clean up.",
                           comment: "Confirmation before a forced stop.")
        case .quit: String(localized: "It ends at once. Unsaved changes are lost.",
                           comment: "Confirmation before a forced quit.")
        }
    }

    /// An action's progress or outcome, shown on its row.
    static func status(_ state: ActionState, _ user: ResourceUser) -> String {
        let name = title(user.group)
        switch (state.action, state.outcome) {
        case (.stop, nil):
            return state.force
                ? String(localized: "Force stopping…", comment: "Status while processes are ended at once.")
                : String(localized: "Stopping…", comment: "Status while Vitals waits up to 5 seconds for processes to exit.")
        case (.quit, nil):
            return state.force
                ? String(localized: "Force quitting…", comment: "Status while an app is ended at once.")
                : String(localized: "Quitting…", comment: "Status while Vitals waits up to 5 seconds for an app to quit.")
        case (.stop, .done):
            return String(localized: "Stopped", comment: "Status: every process of the group exited.")
        case (.quit, .done):
            return String(localized: "\(name) quit", comment: "Status: the app quit. The app's name.")
        case (.stop, .stillRunning(let pids)):
            return state.force
                ? String(localized: "\(pids.count) processes did not stop", comment: "Status after a forced stop. How many still run.")
                : String(localized: "\(pids.count) processes are still running", comment: "Status 5 seconds after a stop. How many still run.")
        case (.quit, .stillRunning):
            return state.force
                ? String(localized: "\(name) did not quit", comment: "Status after a forced quit. The app's name.")
                : String(localized: "\(name) has not quit. It may be waiting for you to save changes.",
                         comment: "Status 5 seconds after asking an app to quit. The app's name.")
        case (_, .notRunning):
            return String(localized: "It was no longer running", comment: "Status: the group had exited before the action.")
        case (.stop, .refused):
            return String(localized: "macOS did not let Vitals stop it", comment: "Status: the stop signal was refused.")
        case (.quit, .refused):
            return String(localized: "macOS did not let Vitals quit it", comment: "Status: the quit request was refused.")
        case (_, .disabled):
            return String(localized: "Actions are off while Vitals shows a recording",
                          comment: "Status in Debug builds that replay a recorded window instead of this Mac.")
        }
    }

    // MARK: - System services

    static func serviceName(_ service: SystemService) -> String {
        switch service {
        case .kernel: String(localized: "macOS kernel", comment: "Name of kernel_task.")
        case .windowServer: String(localized: "WindowServer", comment: "Name of the macOS process that draws the screen.")
        case .spotlight: String(localized: "Spotlight", comment: "Name of the Spotlight indexing processes.")
        case .storageScan: String(localized: "Storage settings", comment: "Name of the processes behind System Settings › Storage.")
        case .camera: String(localized: "Camera", comment: "Name of the camera daemons.")
        case .audio: String(localized: "Core Audio", comment: "Name of the macOS sound daemon.")
        case .timeMachine: String(localized: "Time Machine", comment: "Name of the backup daemons.")
        }
    }

    private static func serviceRole(_ service: SystemService) -> String {
        switch service {
        case .kernel: String(localized: "Runs macOS and cools it down", comment: "Short role of kernel_task.")
        case .windowServer: String(localized: "Draws the screen", comment: "Short role of WindowServer.")
        case .spotlight: String(localized: "Search index", comment: "Short role of Spotlight.")
        case .storageScan: String(localized: "Measures app and file sizes", comment: "Short role of the Storage services.")
        case .camera: String(localized: "Runs the camera", comment: "Short role of the camera daemons.")
        case .audio: String(localized: "Plays and records sound", comment: "Short role of Core Audio.")
        case .timeMachine: String(localized: "Backs up your files", comment: "Short role of Time Machine.")
        }
    }

    private static func serviceExplanation(_ service: SystemService) -> String {
        switch service {
        case .kernel:
            String(localized: "The core of macOS. When the Mac is hot it keeps the CPU busy on purpose, so other work slows down while it cools.",
                   comment: "Explains the kernel row.")
        case .windowServer:
            String(localized: "Draws every window on screen. Many windows, external displays and animations keep it busy.",
                   comment: "Explains the WindowServer row.")
        case .spotlight:
            String(localized: "Indexes files for search. It gets busy after many files change and calms down on its own.",
                   comment: "Explains the Spotlight row.")
        case .storageScan:
            String(localized: "System Settings › Storage measures apps and files. It can keep scanning for as long as System Settings stays open.",
                   comment: "Explains the Storage settings row.")
        case .camera:
            String(localized: "Runs the camera while an app uses it.", comment: "Explains the camera row.")
        case .audio:
            String(localized: "Plays and records sound for every app.", comment: "Explains the Core Audio row.")
        case .timeMachine:
            String(localized: "Backs up your files to the Time Machine disk.", comment: "Explains the Time Machine row.")
        }
    }
}
