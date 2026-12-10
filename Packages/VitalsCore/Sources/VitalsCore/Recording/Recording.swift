import Foundation

/// The recent snapshots behind a verdict, and the verdict Vitals showed for them.
///
/// Saved while dogfooding when a verdict looks wrong, so it can become a fixture. A recording
/// holds real command lines and paths: it stays on this Mac until `vitals-dump --fixture` scrubs
/// it.
public struct Recording: Sendable {
    /// Oldest first, thinned by ``Recorder``.
    public var snapshots: [Snapshot]
    /// What Vitals showed: the steadied diagnosis, with its groups named by root PID.
    public var shown: Verdict
    /// When it was taken.
    public var date: Date

    public init(snapshots: [Snapshot], shown: Verdict, date: Date = Date()) {
        self.snapshots = snapshots
        self.shown = shown
        self.date = date
    }

    /// `~/Library/Logs/Vitals/Recordings`.
    public static var defaultParent: URL {
        URL.homeDirectory.appending(path: "Library/Logs/Vitals/Recordings", directoryHint: .isDirectory)
    }

    /// Writes `window.json` (the snapshots, as a fixture holds them) and `shown.json` into a new
    /// folder named after the date, and returns the folder.
    @discardableResult
    public func write(into parent: URL = Recording.defaultParent) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: date)
        var folder = parent.appending(path: stamp, directoryHint: .isDirectory)
        var suffix = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = parent.appending(path: "\(stamp) \(suffix)", directoryHint: .isDirectory)
            suffix += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = Snapshot.jsonEncoder()
        try encoder.encode(snapshots).write(to: folder.appending(path: "window.json"), options: .atomic)
        try encoder.encode(shown).write(to: folder.appending(path: "shown.json"), options: .atomic)
        return folder
    }

    /// Reads a folder written by ``write(into:)``. `shown.json` is optional, so a fixture's
    /// `window.json` alone can be read too.
    public init(contentsOf folder: URL) throws {
        let decoder = Snapshot.jsonDecoder()
        snapshots = try decoder.decode([Snapshot].self, from: Data(contentsOf: folder.appending(path: "window.json")))
        let shownURL = folder.appending(path: "shown.json")
        if FileManager.default.fileExists(atPath: shownURL.path) {
            shown = try decoder.decode(Verdict.self, from: Data(contentsOf: shownURL))
        } else {
            shown = Verdict.replaying(snapshots)
        }
        date = snapshots.last?.date ?? Date()
    }
}
