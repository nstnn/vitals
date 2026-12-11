import Foundation

/// Reads the name a Claude Code session goes by, such as "Fix login bug".
///
/// Claude Code keeps one small file per running session, `~/.claude/sessions/<pid>.json`, with
/// its name. Only the name is used; conversations, and the key files in the same folder, are never
/// opened. The format is private to Claude Code and can change: a file that is missing or looks
/// different means no name, and the session shows its project folder as before.
struct ClaudeSessionCollector: Sendable {
    var folder = URL.homeDirectory.appending(path: ".claude/sessions", directoryHint: .isDirectory)

    /// The name of the session that runs as `pid` since `startTime`.
    func title(pid: Int32, startTime: Date) -> String? {
        let url = folder.appending(path: "\(pid).json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Self.title(in: data, pid: pid, startTime: startTime)
    }

    static func title(in data: Data, pid: Int32, startTime: Date) -> String? {
        guard let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.pid == pid,
              // An older start than the process's own is a leftover of a session whose pid was reused.
              entry.startedAt / 1000 >= startTime.timeIntervalSince1970 - 2
        else { return nil }
        let words = (entry.name ?? "").split { $0.isWhitespace || $0.isNewline }.joined(separator: " ")
        return words.isEmpty ? nil : String(words.prefix(120))
    }

    private struct Entry: Decodable {
        var pid: Int32
        /// Milliseconds since 1970, a moment after the process started.
        var startedAt: Double
        var name: String?
    }
}
