import Darwin
import Foundation
import VitalsCore

// Debug tool: prints a snapshot as JSON, reports which per-process values are readable, lists the
// process groups, diagnoses the Mac, or turns a recording into a fixture.

let usage = """
    Usage: vitals-dump [--interval <seconds>] [--details] [--access] [--groups] [--diagnose]
           vitals-dump --record <seconds> [--out <folder>]
           vitals-dump --fixture <recording> [--out <folder>]

    Takes two snapshots <interval> seconds apart (default 1) and prints the second as JSON.

      --details   Also read the arguments, working directory and listening ports of
                  your own processes.
      --access    Instead of JSON, report which values could be read, by process owner.
      --groups    Instead of JSON, list the process groups the classifier finds.
                  With --details, also list each group's processes.
      --diagnose  Instead of JSON, print the findings for the two snapshots. Rules that need
                  minutes of history (idle sessions, Spotlight, Storage) cannot match here.
      --record    Watch the Mac as the app does for <seconds>, print each change of the
                  shown findings, then save a recording, as Save Recording in the app does,
                  into --out or ~/Library/Logs/Vitals/Recordings.
      --fixture   Turn a recording (a folder from Save Recording, or a window.json) into a
                  fixture: keep the processes the rules need, replace the home folder, user
                  name, project folders and secret-looking arguments, and check that it
                  replays to the same verdict. Prints what it replaced, for review.
      --out       With --fixture, write window.json and expected.json into this folder.
                  Edit expected.json to the verdict Vitals should have shown.

    Snapshots hold real command lines and paths. Keep them in the Git-ignored dumps/ folder.
    """

var interval = 1.0
var details = false
var access = false
var groups = false
var diagnose = false
var fixture: String?
var record: Double?
var output: String?
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--interval":
        guard let value = arguments.popFirst().flatMap(Double.init), value > 0 else {
            FileHandle.standardError.write(Data("--interval needs a positive number of seconds.\n".utf8))
            exit(64)
        }
        interval = value
    case "--details": details = true
    case "--access": access = true
    case "--groups": groups = true
    case "--diagnose": diagnose = true
    case "--record":
        guard let value = arguments.popFirst().flatMap(Double.init), value > 0 else {
            FileHandle.standardError.write(Data("--record needs a positive number of seconds.\n".utf8))
            exit(64)
        }
        record = value
    case "--fixture", "--out":
        guard let value = arguments.popFirst() else {
            FileHandle.standardError.write(Data("\(argument) needs a path.\n".utf8))
            exit(64)
        }
        if argument == "--fixture" { fixture = value } else { output = value }
    case "--help", "-h":
        print(usage)
        exit(0)
    default:
        FileHandle.standardError.write(Data("Unknown argument \(argument). Use --help.\n".utf8))
        exit(64)
    }
}

if let fixture {
    do {
        try makeFixture(from: URL(filePath: fixture), into: output.map { URL(filePath: $0) })
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
} else if let record {
    // Print each change as it happens, also into a file.
    setvbuf(stdout, nil, _IOLBF, 0)
    let monitor = Monitor()
    monitor.start()
    var shown: [String]?
    let end = ContinuousClock.now + .seconds(record)
    while ContinuousClock.now < end {
        try await Task.sleep(for: .seconds(1))
        let ids = monitor.diagnosis.findings.map(\.id)
        if monitor.snapshot != nil, ids != shown {
            shown = ids
            print(Verdict(monitor.diagnosis, classification: monitor.classification).lines.joined(separator: " "))
        }
    }
    monitor.stop()
    guard let recording = monitor.recording() else {
        FileHandle.standardError.write(Data("Nothing was sampled.\n".utf8))
        exit(1)
    }
    let folder = try output.map { url -> URL in
        let folder = URL(filePath: url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try recording.write(into: folder)
    } ?? recording.write()
    print("Saved \(recording.snapshots.count) snapshots to \(folder.path)")
    exit(0)
} else if output != nil {
    FileHandle.standardError.write(Data("--out needs --fixture or --record.\n".utf8))
    exit(64)
}

let currentUser = getuid()
let options: Sampler.Options
if access {
    // Try every read on every process; the report counts what succeeded.
    options = Sampler.Options(readsCommandLine: { _ in true }, readsListeningPorts: { _ in true })
} else if details {
    options = Sampler.Options(
        readsCommandLine: { $0.userID == currentUser },
        readsListeningPorts: { $0.userID == currentUser }
    )
} else if groups || diagnose {
    options = .classifying()
} else {
    options = Sampler.Options()
}

let sampler = Sampler(options: options)
let first = await sampler.sample()
try await Task.sleep(for: .seconds(interval))
let snapshot = await sampler.sample()

if diagnose {
    print(diagnosisReport([first, snapshot]))
} else if access {
    print(accessReport(snapshot.processes))
} else if groups {
    print(groupReport(Classifier.classify(snapshot), snapshot: snapshot, listsMembers: details))
} else {
    let data = try Snapshot.jsonEncoder().encode(snapshot)
    FileHandle.standardOutput.write(data)
    print()
}

func accessReport(_ processes: [ProcessSample]) -> String {
    let columns: [(String, (ProcessSample) -> Bool)] = [
        ("path", { $0.executablePath != nil }),
        ("footprint", { $0.footprintBytes != nil }),
        ("cpu-time", { $0.cpuTimeSeconds != nil }),
        ("ps-only", { $0.footprintBytes == nil && $0.residentBytes != nil }),
        ("args", { $0.arguments != nil }),
        ("cwd", { $0.workingDirectory != nil }),
        ("ports", { $0.listeningPorts != nil }),
    ]
    func owner(_ process: ProcessSample) -> String {
        process.userID == currentUser ? "you" : process.userID == 0 ? "root" : "other users"
    }
    func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text + String(repeating: " ", count: width - text.count)
    }

    var lines = ["Readable values by process owner (count of processes):", ""]
    lines.append(pad("owner", 13) + pad("total", 7) + columns.map { pad($0.0, 11) }.joined())
    for group in ["you", "root", "other users"] {
        let members = processes.filter { owner($0) == group }
        lines.append(pad(group, 13) + pad("\(members.count)", 7)
            + columns.map { column in pad("\(members.filter(column.1).count)", 11) }.joined())
    }

    let names: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "mds", "mds_stores", "mdworker_shared",
        "StorageManagementService", "coreaudiod", "appleh13camerad", "backupd",
    ]
    lines += ["", "Named system processes (y = readable):", ""]
    for process in processes.filter({ names.contains($0.name) }).sorted(by: { ($0.name, $0.pid) < ($1.name, $1.pid) }) {
        let user = getpwuid(process.userID).map { String(cString: $0.pointee.pw_name) } ?? "\(process.userID)"
        let flags = columns.map { "\($0.0)=\($0.1(process) ? "y" : "n")" }.joined(separator: " ")
        lines.append(pad(process.name, 26) + pad("pid \(process.pid)", 10) + pad(user, 20) + flags)
    }
    return lines.joined(separator: "\n")
}

func groupReport(_ classification: Classification, snapshot: Snapshot, listsMembers: Bool) -> String {
    let processes = Dictionary(uniqueKeysWithValues: snapshot.processes.map { ($0.pid, $0) })
    func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text + String(repeating: " ", count: width - text.count)
    }
    let ids = Dictionary(uniqueKeysWithValues: classification.groups.enumerated().map { ($1.id, $0 + 1) })
    var lines = [pad("#", 5) + pad("kind", 15) + pad("name", 28) + pad("procs", 7) + pad("memory", 11)
        + pad("cpu", 8) + "details"]
    for (index, group) in classification.groups.enumerated() {
        let memory = Int64(clamping: group.memoryBytes).formatted(.byteCount(style: .memory))
            + (group.memoryIsLowerBound ? "+" : "")
        let cpu = group.cpuPercent.map { String(format: "%.1f", $0) } ?? "-"
        var details: [String] = []
        if let tool = group.jvmTool { details.append(tool.rawValue) }
        if let tool = group.devServerTool { details.append(tool.rawValue) }
        if let service = group.service { details.append(service.rawValue) }
        if !group.listeningPorts.isEmpty { details.append("ports " + group.listeningPorts.map(String.init).joined(separator: ",")) }
        if let owner = group.owningSessionID { details.append("session #\(ids[owner].map(String.init) ?? "?")") }
        if group.isLaunchedByClaude { details.append("by Claude") }
        let age = Duration.seconds(Date().timeIntervalSince(group.startTime))
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
        details.append("up \(age)")
        lines.append(pad("\(index + 1)", 5) + pad(group.kind.rawValue, 15) + pad(String((group.title ?? group.name).prefix(27)), 28)
            + pad("\(group.processCount)", 7) + pad(memory, 11) + pad(cpu, 8) + details.joined(separator: " · "))
        if listsMembers {
            for pid in group.pids {
                lines.append("       \(pad("\(pid)", 7))\(processes[pid]?.name ?? "?")")
            }
        }
    }
    lines += ["", "+ = lower bound: some members only expose resident memory."]
    return lines.joined(separator: "\n")
}

func diagnosisReport(_ snapshots: [Snapshot]) -> String {
    let window = DiagnosisWindow(snapshots)
    let diagnosis = Diagnostician.diagnose(window)
    var lines = ["Level: \(diagnosis.level.rawValue)"]
    for finding in diagnosis.findings {
        var details: [String] = []
        let names = finding.groupIDs.map { id in
            window.classification?.group(id: id).map { "\($0.kind.rawValue) \($0.name) (pid \($0.rootPID))" } ?? id
        }
        if !names.isEmpty { details.append(names.joined(separator: ", ")) }
        if let bytes = finding.bytes { details.append(Int64(clamping: bytes).formatted(.byteCount(style: .memory))) }
        if let cpu = finding.cpuPercent { details.append(String(format: "CPU %.0f%%", cpu)) }
        if let port = finding.port { details.append(":\(port)") }
        lines.append("- \(finding.level.rawValue) \(finding.kind.rawValue): " + details.joined(separator: " · "))
    }
    return lines.joined(separator: "\n")
}

func makeFixture(from source: URL, into folder: URL?) throws {
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder) else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: source.path])
    }
    let shown: Verdict?
    let snapshots: [Snapshot]
    if isFolder.boolValue {
        let recording = try Recording(contentsOf: source)
        snapshots = recording.snapshots
        let hasShown = FileManager.default.fileExists(atPath: source.appending(path: "shown.json").path)
        shown = hasShown ? recording.shown : nil
    } else {
        snapshots = try Snapshot.jsonDecoder().decode([Snapshot].self, from: Data(contentsOf: source))
        shown = nil
    }
    guard !snapshots.isEmpty else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: source.path]) }

    let result = FixtureMaker(homeDirectory: NSHomeDirectory(), userName: NSUserName()).make(snapshots)
    var lines: [String] = []
    let span = snapshots.last!.date.timeIntervalSince(snapshots.first!.date)
    lines.append("Snapshots: \(snapshots.count) over \(Int(span / 60)) min \(Int(span) % 60) s")
    lines.append("Processes in the latest snapshot: \(result.processCounts.before) -> \(result.processCounts.after)"
        + (result.isPruned ? "" : " (not pruned: dropping processes changed the verdict)"))
    if let shown {
        lines += ["", "Shown in the app (steadied):"] + shown.lines.map { "  " + $0 }
    }
    lines += ["", "Replayed at once:"] + result.originalVerdict.lines.map { "  " + $0 }
    if result.verdict != result.originalVerdict {
        lines += ["", "WARNING: the fixture replays differently:"] + result.verdict.lines.map { "  " + $0 }
    }
    lines += ["", "Replaced (for your review only; never commit this list):"]
    lines += result.replacements.map { "  \($0.original) -> \($0.replacement)" }
    lines.append("  \(result.redactions) arguments or values -> \(FixtureMaker.redacted)")

    // Whatever is left under the home folder: folder names can still be private.
    var remaining = Set<String>()
    for process in result.snapshots.flatMap(\.processes) {
        let texts = [process.executablePath, process.workingDirectory].compactMap { $0 } + (process.arguments ?? [])
        for text in texts {
            guard let range = text.range(of: FixtureMaker.home + "/") else { continue }
            let rest = text[range.upperBound...].split(separator: "/", omittingEmptySubsequences: true).prefix(3)
            remaining.insert(FixtureMaker.home + "/" + rest.joined(separator: "/"))
        }
    }
    lines += ["", "Paths left under \(FixtureMaker.home) (check the folder names):"]
    lines += remaining.sorted().prefix(40).map { "  " + $0 }
    if remaining.count > 40 { lines.append("  … \(remaining.count - 40) more") }

    if let folder {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = Snapshot.jsonEncoder()
        try encoder.encode(result.snapshots).write(to: folder.appending(path: "window.json"), options: .atomic)
        try encoder.encode(result.verdict).write(to: folder.appending(path: "expected.json"), options: .atomic)
        lines += ["", "Wrote window.json and expected.json to \(folder.path).",
                  "Edit expected.json to the verdict Vitals should have shown, then review window.json."]
    } else {
        lines += ["", "Nothing written. Add --out <folder> to write the fixture."]
    }
    print(lines.joined(separator: "\n"))
}
