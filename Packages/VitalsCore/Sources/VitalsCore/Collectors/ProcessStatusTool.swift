import Foundation

/// Reads CPU and resident memory for every process through `/bin/ps`.
///
/// macOS denies `proc_pid_rusage` on root and system-user processes to unprivileged apps. `ps` is
/// installed setuid root, so it can read them. One run costs about 10 ms.
enum ProcessStatusTool {
    struct Entry: Sendable, Hashable {
        /// `ps`'s decaying average; 100 means one full core.
        var cpuPercent: Double
        var residentBytes: UInt64
    }

    static func read() -> [Int32: Entry] {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-axo", "pid=,pcpu=,rss="]
        // The C locale keeps "12.5" from turning into "12,5".
        process.environment = ["LC_ALL": "C"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return [:]
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [:] }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// Parses lines of `pid pcpu rss`, with the resident size in KiB. Skips malformed lines.
    static func parse(_ text: String) -> [Int32: Entry] {
        var entries: [Int32: Entry] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 3,
                  let pid = Int32(fields[0]),
                  let cpu = Double(fields[1]),
                  let kibibytes = UInt64(fields[2])
            else { continue }
            entries[pid] = Entry(cpuPercent: cpu, residentBytes: kibibytes * 1024)
        }
        return entries
    }
}
