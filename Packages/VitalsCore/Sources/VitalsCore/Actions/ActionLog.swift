import Foundation

/// Appends one line per action to `~/Library/Logs/Vitals/actions.log`, so the user can see what
/// Vitals stopped or quit, and when. A failure to write never blocks the action.
///
/// Each line holds tab-separated fields: the time (ISO 8601, UTC), the action (`stop`,
/// `force-stop`, `quit`, `force-quit`), the group's kind and name, the pids the action reached,
/// and the outcome.
public struct ActionLog: Sendable {
    public var url: URL

    public init(url: URL = ActionLog.defaultURL) {
        self.url = url
    }

    public static var defaultURL: URL {
        URL.homeDirectory.appending(path: "Library/Logs/Vitals/actions.log", directoryHint: .notDirectory)
    }

    public func append(_ entry: Entry) {
        LogFile.append(entry.line, to: url)
    }

    public struct Entry: Sendable, Hashable {
        public var date: Date
        public var action: GroupAction
        public var force: Bool
        public var group: ProcessGroup
        /// The pids the action signaled or asked to quit.
        public var pids: [Int32]
        public var outcome: ActionOutcome

        public init(date: Date = Date(), action: GroupAction, force: Bool, group: ProcessGroup, pids: [Int32], outcome: ActionOutcome) {
            self.date = date
            self.action = action
            self.force = force
            self.group = group
            self.pids = pids
            self.outcome = outcome
        }

        var line: String {
            let verb = force ? "force-\(action.rawValue)" : action.rawValue
            let result = switch outcome {
            case .done: "done"
            case .stillRunning(let pids): "still running: \(pids.map(String.init).joined(separator: " "))"
            case .notRunning: "not running"
            case .refused: "refused"
            case .disabled: "disabled"
            }
            return [
                date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
                verb,
                group.kind.rawValue,
                group.name,
                pids.map(String.init).joined(separator: " "),
                result,
            ]
            .map { $0.replacing(/[\t\r\n]/, with: " ") }
            .joined(separator: "\t")
        }
    }
}
