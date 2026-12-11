import Foundation

/// Turns a recording into a test fixture that can be committed.
///
/// A recording holds every process with real paths and command lines. The fixture keeps only the
/// processes the rules and the verdict need, and replaces what identifies the user: the home
/// folder, the user name, project folders, email addresses and secret-looking arguments. The
/// result is checked by replaying it: if dropping processes changed the verdict, every process is
/// kept instead. Anything else private is the reviewer's job, so the maker lists what it replaced.
public struct FixtureMaker: Sendable {
    public struct Result: Sendable {
        public var snapshots: [Snapshot]
        /// What the rules find in the input, replayed at once.
        public var originalVerdict: Verdict
        /// What they find in `snapshots`. Equal to `originalVerdict` unless scrubbing changed it.
        public var verdict: Verdict
        /// Processes in the latest snapshot, before and after.
        public var processCounts: (before: Int, after: Int)
        /// Whether processes were dropped; `false` when dropping them changed the verdict.
        public var isPruned: Bool
        /// Every text that was replaced, and its replacement. For the reviewer; never commit it.
        public var replacements: [(original: String, replacement: String)]
        /// How many arguments or argument values were replaced by `redacted`.
        public var redactions: Int
    }

    /// The home folder of the user who recorded, such as `/Users/<name>`.
    public var homeDirectory: String
    public var userName: String
    public var thresholds: Thresholds
    /// Groups this large by memory or CPU, in any snapshot, keep their processes. The rules name
    /// the largest groups as the cause.
    public var topGroups: Int = 5

    public static let home = "/Users/me"
    public static let user = "me"
    public static let redacted = "REDACTED"

    public init(homeDirectory: String, userName: String, thresholds: Thresholds = .default) {
        self.homeDirectory = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        self.userName = userName
        self.thresholds = thresholds
    }

    public func make(_ snapshots: [Snapshot]) -> Result {
        let original = Verdict.replaying(snapshots, thresholds: thresholds)
        var scrubber = Scrubber(home: homeDirectory, userName: userName, snapshots: snapshots)
        let pruned = prune(snapshots)
        var output = pruned.map { scrubber.scrub($0) }
        var verdict = Verdict.replaying(output, thresholds: thresholds)
        var isPruned = true
        if verdict != original {
            scrubber = Scrubber(home: homeDirectory, userName: userName, snapshots: snapshots)
            output = snapshots.map { scrubber.scrub($0) }
            verdict = Verdict.replaying(output, thresholds: thresholds)
            isPruned = false
        }
        return Result(
            snapshots: output,
            originalVerdict: original,
            verdict: verdict,
            processCounts: (snapshots.last?.processes.count ?? 0, output.last?.processes.count ?? 0),
            isPruned: isPruned,
            replacements: scrubber.replacements.sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
            redactions: scrubber.redactions
        )
    }

    // MARK: - Pruning

    /// Keeps, in each snapshot, the groups some rule reads (sessions, builds, dev servers, JVMs,
    /// system services), the groups the verdict names, and the largest groups by memory and by
    /// CPU, plus every ancestor of what it keeps, so the process tree keeps its shape.
    func prune(_ snapshots: [Snapshot]) -> [Snapshot] {
        let window = DiagnosisWindow(snapshots, duration: thresholds.longestDuration + 60)
        let named = Set(Diagnostician.diagnose(window, thresholds: thresholds).findings.flatMap(\.groupIDs))
        return snapshots.map { snapshot in
            let groups = Classifier.classify(snapshot).groups
            var keep = Set<String>()
            for group in groups where ![ProcessGroup.Kind.app, .other].contains(group.kind) || named.contains(group.id) {
                keep.insert(group.id)
            }
            keep.formUnion(groups.filter { $0.memoryBytes > 0 }
                .sorted { $0.memoryBytes > $1.memoryBytes }.prefix(topGroups).map(\.id))
            keep.formUnion(groups.filter { ($0.cpuPercent ?? 0) > 0 }
                .sorted { $0.cpuPercent! > $1.cpuPercent! }.prefix(topGroups).map(\.id))

            let parents = Dictionary(snapshot.processes.map { ($0.pid, $0.parentPID) }, uniquingKeysWith: { first, _ in first })
            var pids = Set<Int32>()
            for group in groups where keep.contains(group.id) {
                for pid in group.pids {
                    var current: Int32? = pid
                    while let next = current, pids.insert(next).inserted, next != 0 {
                        current = parents[next]
                    }
                }
            }
            var copy = snapshot
            copy.processes = snapshot.processes.filter { pids.contains($0.pid) }
            return copy
        }
    }
}

/// Replaces private text in snapshots, the same way in every snapshot.
struct Scrubber {
    let home: String
    let userName: String
    /// Working folders under the home folder, longest first, and their stand-ins.
    let projects: [(path: String, replacement: String)]
    /// The user name as a whole word.
    let userPattern: Regex<AnyRegexOutput>?
    private(set) var replacements: [String: String] = [:]
    private(set) var redactions = 0

    init(home: String, userName: String, snapshots: [Snapshot]) {
        self.home = home
        self.userName = userName
        userPattern = userName.isEmpty || userName == FixtureMaker.user ? nil
            : try? Regex("\\b" + NSRegularExpression.escapedPattern(for: userName) + "\\b")
        // Every working folder under the home folder, except in Library and dot folders, is a
        // project and gets a numbered stand-in, in order of the paths.
        let folders = Set(snapshots.flatMap(\.processes).compactMap(\.workingDirectory))
            .filter { $0.hasPrefix(home + "/") && !Self.isLibraryPath($0, home: home) }
            .sorted()
        projects = folders.enumerated()
            .map { ($1, "\(FixtureMaker.home)/Projects/project-\($0 + 1)") }
            .sorted { $0.path.count > $1.path.count }
    }

    static func isLibraryPath(_ path: String, home: String) -> Bool {
        path.hasPrefix(home + "/Library/") || path.hasPrefix(home + "/.")
    }

    mutating func scrub(_ snapshot: Snapshot) -> Snapshot {
        var copy = snapshot
        copy.processes = snapshot.processes.map { process in
            var process = process
            process.command = text(process.command)
            process.executablePath = process.executablePath.map { text($0) }
            process.workingDirectory = process.workingDirectory.map { text($0) }
            process.arguments = process.arguments.map { arguments($0) }
            process.sessionTitle = process.sessionTitle.map { redact($0) }
            return process
        }
        return copy
    }

    mutating func arguments(_ arguments: [String]) -> [String] {
        var output: [String] = []
        var redactNext = false
        for argument in arguments {
            if redactNext {
                redactNext = false
                output.append(redact(argument))
                continue
            }
            if argument.firstMatch(of: Self.secretFlag) != nil {
                redactNext = true
                output.append(argument)
            } else if let match = argument.firstMatch(of: Self.secretAssignment) {
                output.append(String(match.1) + "=" + redact(String(match.2)))
            } else if argument.hasPrefix("{") || argument.hasPrefix("[") {
                output.append(redact(argument))
            } else {
                output.append(tokens(text(argument)))
            }
        }
        return output
    }

    /// Replaces project folders, the home folder, the user name and email addresses.
    mutating func text(_ text: String) -> String {
        var result = text
        for project in projects where result.contains(project.path) {
            result = result.replacing(project.path, with: project.replacement)
            replacements[project.path] = project.replacement
        }
        if result.contains(home) {
            result = result.replacing(home, with: FixtureMaker.home)
            replacements[home] = FixtureMaker.home
        }
        for match in result.matches(of: Self.email) {
            replacements[String(result[match.range])] = "user@example.com"
        }
        result = result.replacing(Self.email, with: "user@example.com")
        if let userPattern, result.contains(userPattern) {
            replacements[userName] = FixtureMaker.user
            result = result.replacing(userPattern, with: FixtureMaker.user)
        }
        return result
    }

    /// Long random-looking runs of letters and digits outside paths: keys, tokens, hashes, IDs.
    mutating func tokens(_ argument: String) -> String {
        guard !argument.contains("/") else { return argument }
        var result = argument
        for match in argument.matches(of: Self.longToken).reversed() {
            let run = argument[match.range]
            guard run.contains(where: \.isNumber), run.contains(where: \.isLetter) else { continue }
            result.replaceSubrange(match.range, with: FixtureMaker.redacted)
            redactions += 1
        }
        return result
    }

    private mutating func redact(_ value: String) -> String {
        redactions += 1
        return FixtureMaker.redacted
    }

    /// `--token`, `--api-key`, `-password`: the next argument is the secret.
    nonisolated(unsafe) static let secretFlag =
        /^-{1,2}[A-Za-z0-9_.\-]*(?:token|secret|password|passwd|api[-_.]?key|credential)$/.ignoresCase()
    /// `--token=…`, `-Ddb.password=…`, `API_KEY=…`.
    nonisolated(unsafe) static let secretAssignment =
        /^(-{0,2}[A-Za-z0-9_.\-]*(?:token|secret|password|passwd|api[-_.]?key|credential|auth)[A-Za-z0-9_.\-]*)=(.+)$/.ignoresCase()
    nonisolated(unsafe) static let email = /[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/
    nonisolated(unsafe) static let longToken = /[A-Za-z0-9_+\-]{32,}/
}
