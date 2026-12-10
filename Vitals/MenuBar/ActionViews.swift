import SwiftUI
import VitalsCore

/// The confirmation the popover shows inline, at most one at a time. The popover is a menu bar
/// panel that closes when another window takes focus, so the question stays inside it.
struct PendingAction: Equatable {
    var groupID: String
    var action: GroupAction
    /// A forced stop or quit, asked separately after the normal one left processes running.
    var force: Bool
}

/// The confirmation, progress or outcome of a row's action, under the row.
struct ActionPanel: View {
    let user: ResourceUser
    let actions: ActionRunner
    @Binding var pending: PendingAction?

    var body: some View {
        if let pending, pending.groupID == user.id {
            ConfirmationView(user: user, pending: pending, survivors: survivors) {
                actions.perform(pending.action, on: user, force: pending.force)
                self.pending = nil
            } cancel: {
                self.pending = nil
            }
        } else if let state = actions.state(of: user.id) {
            status(state)
        }
    }

    /// Whether the panel shows anything for this row.
    static func isVisible(for user: ResourceUser, actions: ActionRunner, pending: PendingAction?) -> Bool {
        pending?.groupID == user.id || actions.state(of: user.id) != nil
    }

    private var survivors: Int {
        if case .stillRunning(let pids)? = actions.state(of: user.id)?.outcome { pids.count } else { 0 }
    }

    private func status(_ state: ActionState) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if state.isRunning {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: Self.symbol(state.outcome))
                    .foregroundStyle(Self.color(state.outcome))
                    .accessibilityHidden(true)
            }
            Text(verbatim: Wording.status(state, user))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if case .stillRunning? = state.outcome, !state.force {
                Button {
                    pending = PendingAction(groupID: user.id, action: state.action, force: true)
                } label: {
                    Text(verbatim: Wording.confirmButton(state.action, force: true) + "…")
                }
                .controlSize(.small)
            }
            if !state.isRunning {
                Button {
                    actions.dismiss(user.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Dismiss", comment: "Hides the outcome of a stop or quit action."))
            }
        }
        .font(.caption)
    }

    private static func symbol(_ outcome: ActionOutcome?) -> String {
        switch outcome {
        case .done: "checkmark.circle.fill"
        case .stillRunning, .refused: "exclamationmark.triangle.fill"
        case .notRunning, .disabled, nil: "info.circle"
        }
    }

    private static func color(_ outcome: ActionOutcome?) -> Color {
        switch outcome {
        case .done: .green
        case .stillRunning, .refused: .orange
        case .notRunning, .disabled, nil: .secondary
        }
    }
}

/// "Stop Next.js build · shop?", what it does, and the two buttons. Return does not confirm:
/// only a click does, while Escape cancels.
private struct ConfirmationView: View {
    let user: ResourceUser
    let pending: PendingAction
    let survivors: Int
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: pending.force
                 ? Wording.forceTitle(pending.action, user, survivors: survivors)
                 : Wording.confirmTitle(pending.action, user))
                .fontWeight(.semibold)
            Text(verbatim: pending.force ? Wording.forceMessage(pending.action) : Wording.confirmMessage(pending.action, user))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Spacer()
                Button(action: cancel) {
                    Text("Cancel", comment: "Button: do not stop or quit.")
                }
                .keyboardShortcut(.cancelAction)
                Button(role: .destructive, action: confirm) {
                    Text(verbatim: Wording.confirmButton(pending.action, force: pending.force))
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .controlSize(.small)
            .padding(.top, 4)
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(.background, in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        .accessibilityElement(children: .contain)
    }
}
