import Foundation
import Observation

/// How an action ended.
public enum ActionOutcome: Sendable, Hashable {
    /// Every process exited, or the app quit.
    case done
    /// These processes were still running when the grace period ended. A forced action may end them.
    case stillRunning([Int32])
    /// Nothing of the group runs any more, or its pids now name other processes.
    case notRunning
    /// macOS refused the signal or the quit request.
    case refused
    /// Actions are off, as while a recorded window is replayed.
    case disabled
}

/// A group's action: running while `outcome` is `nil`.
public struct ActionState: Sendable, Hashable {
    public var action: GroupAction
    public var force: Bool
    public var outcome: ActionOutcome?

    public init(action: GroupAction, force: Bool, outcome: ActionOutcome? = nil) {
        self.action = action
        self.force = force
        self.outcome = outcome
    }

    public var isRunning: Bool { outcome == nil }
}

/// Runs the actions the user confirmed and remembers how each went, by group ID, until the
/// group is gone. Every action is written to the ``ActionLog``.
@MainActor
@Observable
public final class ActionRunner {
    public private(set) var states: [String: ActionState] = [:]
    /// Off while a recorded window is shown: its pids and apps are not this Mac's.
    @ObservationIgnored public var isEnabled = true
    /// Called after each action, so the monitor can scan again.
    @ObservationIgnored var onFinish: (() -> Void)?
    @ObservationIgnored private let context: ActionContext
    @ObservationIgnored private let gracePeriod: Duration
    @ObservationIgnored private let log: ActionLog

    public init(context: ActionContext = .current, gracePeriod: Duration = .seconds(5), log: ActionLog = ActionLog()) {
        self.context = context
        self.gracePeriod = gracePeriod
        self.log = log
    }

    public func state(of groupID: String) -> ActionState? {
        states[groupID]
    }

    /// Runs `action` on the group of `user`, whose processes are the ones the user saw. Set
    /// `force` only after the user confirmed a forced stop or quit separately; it then reaches only
    /// the processes the previous attempt left running, the ones the user was told about.
    public func perform(_ action: GroupAction, on user: ResourceUser, force: Bool = false) {
        let id = user.id
        guard states[id]?.isRunning != true else { return }
        var user = user
        if force, case .stillRunning(let survivors)? = states[id]?.outcome {
            user.processes = user.processes.filter { survivors.contains($0.pid) }
        }
        guard isEnabled else {
            states[id] = ActionState(action: action, force: force, outcome: .disabled)
            return
        }
        states[id] = ActionState(action: action, force: force)
        Task {
            let (pids, outcome) = await run(action, on: user, force: force)
            log.append(.init(action: action, force: force, group: user.group, pids: pids, outcome: outcome))
            // A group that vanished meanwhile was forgotten; an app that relaunches later keeps its
            // ID and must not show this outcome.
            if states[id] != nil {
                states[id] = ActionState(action: action, force: force, outcome: outcome)
            }
            onFinish?()
        }
    }

    /// Forgets a finished action, such as a failure the user has read.
    public func dismiss(_ groupID: String) {
        guard states[groupID]?.isRunning == false else { return }
        states[groupID] = nil
    }

    /// Forgets every finished action, such as when the popover closes.
    public func dismissFinished() {
        if states.values.contains(where: { !$0.isRunning }) {
            states = states.filter(\.value.isRunning)
        }
    }

    /// Forgets the actions of groups that no longer run.
    func keepOnly(_ groupIDs: Set<String>) {
        if states.keys.contains(where: { !groupIDs.contains($0) }) {
            states = states.filter { groupIDs.contains($0.key) }
        }
    }

    private func run(_ action: GroupAction, on user: ResourceUser, force: Bool) async -> ([Int32], ActionOutcome) {
        switch action {
        case .stop:
            let terminator = ProcessTerminator(context: context, gracePeriod: gracePeriod)
            let result = await terminator.stop(user.processes, force: force)
            let outcome: ActionOutcome = if !result.survivors.isEmpty {
                .stillRunning(result.survivors)
            } else if !result.signaled.isEmpty {
                .done
            } else if !result.refused.isEmpty {
                .refused
            } else {
                .notRunning
            }
            return (result.signaled, outcome)
        case .quit:
            let quitter = AppQuitter(context: context, gracePeriod: gracePeriod)
            let result = await quitter.quit(user.group, processes: user.processes, force: force)
            let outcome: ActionOutcome = if !result.survivors.isEmpty {
                .stillRunning(result.survivors)
            } else if !result.requested.isEmpty {
                .done
            } else if !result.refused.isEmpty {
                .refused
            } else {
                .notRunning
            }
            return (result.requested, outcome)
        }
    }
}
