import SwiftUI

/// Settings › Switch keyholder: the key passes to someone else while the lock
/// and the streak go on.
///
/// Locked, there are two ways: the keyholder lets go of the key, or the
/// emergency unlock, which they can't refuse. Not locked, nobody has to agree.
/// Either way the keyholder has the key until someone new accepts, and never
/// sees who that is.
struct SwitchKeyholderView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    /// The switch is agreed: straight to the invite to send.
    var sending = false

    private enum Way { case ask, emergency }

    @State private var way: Way = .ask
    @State private var invite: SwitchInvite?

    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }
    private var block: Block? { state.snapshot?.block?.isActive == true ? state.snapshot?.block : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let invite {
                        SendKeyPage(code: invite.code, mode: .holdMine,
                                    intro: String(localized: "Send it to the person you choose. \(holder) keeps your key until they accept."),
                                    expiresAt: invite.expiresAt)
                    } else if sending {
                        ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
                    } else if let block {
                        choose(block)
                    } else {
                        notLocked
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(Theme.night.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { if sending, invite == nil { await loadInvite() } }
            // Someone accepted while this was open: the home page says who.
            .onChange(of: state.snapshot?.keyholder?.key.id) { _, _ in
                state.path = []
                dismiss()
            }
        }
        .nightSheet()
    }

    /// Without one there is nothing to send: the page closes, and what went
    /// wrong shows on the page behind it.
    private func loadInvite() async {
        invite = await state.switchInvite()
        if invite == nil { dismiss() }
    }

    // MARK: Locked

    @ViewBuilder
    private func choose(_ block: Block) -> some View {
        TitleText(String(localized: "Switch *keyholder*"), size: 40)
        Text("\(holder) has your key now. They won't see who you choose next.")
            .foregroundStyle(.skyMuted)
            .fixedSize(horizontal: false, vertical: true)

        VStack(spacing: 10) {
            option(.ask, title: String(localized: "Ask \(holder) to let go"),
                   detail: String(localized: "If they say yes, you choose who's next. You stay locked and your streak continues."))
            option(.emergency, title: String(localized: "Emergency unlock"),
                   detail: String(localized: "\(holder) can't refuse. Your lock ends after \(block.coolingOffHours) hours and your streak resets."))
        }

        VStack(spacing: 14) {
            Button {
                switch way {
                case .ask:
                    Task {
                        guard await state.askToSwitch() else { return }
                        // Home, where the answer will show.
                        state.path = []
                        dismiss()
                    }
                case .emergency:
                    // Its own page, which asks before anything starts.
                    state.sheet = .breakGlass
                }
            } label: {
                switch way {
                case .ask: NameLabel(String(localized: "Ask \(holder)"), short: String(localized: "Ask"))
                case .emergency: Text("Continue")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(state.busy)

            Text(way == .ask ? String(localized: "\(holder) is told as soon as you ask.")
                 : String(localized: "Nothing starts until you confirm on the next page."))
                .font(Theme.small)
                .foregroundStyle(.skyMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }

    private func option(_ option: Way, title: String, detail: String) -> some View {
        Button {
            way = option
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Rectangle()
                    .fill(option == way ? Theme.allowance : Theme.divider)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(Theme.sans(17, .semibold))
                    Text(detail)
                        .font(Theme.label)
                        .foregroundStyle(.skyMuted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(option == way ? Theme.divider : Theme.panel))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(option == way ? [.isSelected] : [])
    }

    // MARK: Not locked

    @ViewBuilder
    private var notLocked: some View {
        TitleText(String(localized: "Switch *keyholder*"), size: 40)
        Text("\(holder) keeps your key until someone new accepts. They're told then, but not who it is.")
            .foregroundStyle(.skyMuted)
            .fixedSize(horizontal: false, vertical: true)
        Button("Choose who's next") { Task { await loadInvite() } }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(state.busy)
    }
}

/// On the home page: how the switch to another keyholder is going. A card
/// where there is something to do, a note otherwise.
struct SwitchNote: View {
    @EnvironmentObject private var state: AppState
    let keySwitch: KeySwitch
    let note: KeySwitch.Note
    let holder: String
    let isLocked: Bool
    let now: Date

    /// The notes that ask for something, under the title. The others sit
    /// above the page's main button.
    static func isOnTop(_ note: KeySwitch.Note) -> Bool {
        switch note {
        case .agreed, .handedBack, .sent: return true
        case .waiting, .refused, .unanswered, .ranOut, .done: return false
        }
    }

    var body: some View {
        switch note {
        case .waiting:
            HStack(alignment: .center, spacing: 12) {
                words(String(localized: "Asked \(holder) to let go"), String(localized: "Waiting. You're still locked."))
                Spacer(minLength: 0)
                cancel
            }
            .panel(padding: 14)
        case .agreed:
            card(String(localized: "\(holder) said yes to the switch"),
                 withDeadline { String(localized: "Choose someone by \($0). \(holder) keeps your key until they accept.") }) {
                sendButton(String(localized: "Choose who's next"))
            }
        case .handedBack:
            card(String(localized: "\(holder) wants to stop holding your key"),
                 withDeadline {
                     isLocked ? String(localized: "Choose someone by \($0). Until then, you can still ask \(holder) for time.")
                              : String(localized: "Choose someone by \($0). \(holder) keeps your key until they accept.")
                 }) {
                sendButton(String(localized: "Choose who's next"))
            }
        case .sent:
            card(String(localized: "Waiting for someone to accept"),
                 withDeadline {
                     if keySwitch.quiet && !isLocked {
                         String(localized: "The invite works until \($0). Locking before then cancels it.")
                     } else if keySwitch.isHandedBack && isLocked {
                         String(localized: "The invite works until \($0). Until then, you can still ask \(holder) for time.")
                     } else {
                         String(localized: "The invite works until \($0). \(holder) keeps your key until they accept.")
                     }
                 }) {
                HStack(spacing: 6) {
                    sendButton(String(localized: "Show the invite"))
                    // A key that was handed back can't be refused.
                    if !keySwitch.isHandedBack { cancel.padding(.horizontal, 10) }
                }
            }
        case .refused:
            words(String(localized: "\(holder) said no to the switch"), String(localized: "Ask again, or use the emergency unlock."))
        case .unanswered:
            words(String(localized: "\(holder) didn't answer about the switch"), String(localized: "Ask again, or use the emergency unlock."))
        case .ranOut:
            words(String(localized: "The switch ran out"), String(localized: "\(holder) still has your key. You can ask again."))
        case .done:
            words(String(localized: "\(holder) has your key now"),
                  isLocked ? String(localized: "Your lock and your streak continue.")
                           : String(localized: "You can lock whenever you want."))
        }
    }

    /// Words that say when the 7 days end, with the date standing out.
    private func withDeadline(_ words: (String) -> String) -> Text {
        guard let expiresAt = keySwitch.expiresAt else {
            return Text("\(holder) keeps your key until someone accepts.")
        }
        let date = expiresAt.deadline(from: now)
        let all = words(date)
        guard let range = all.range(of: date) else { return Text(all) }
        return Text(all[..<range.lowerBound]) + Text(date).foregroundStyle(.skyAllowance) + Text(all[range.upperBound...])
    }

    private func words(_ title: String, _ detail: String) -> some View { words(title, Text(detail)) }

    private func words(_ title: String, _ detail: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.sans(14, .semibold))
                .foregroundStyle(.skyText)
            detail
                .font(Theme.label)
                .foregroundStyle(.skyMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func card<Actions: View>(_ title: String, _ detail: Text,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            words(title, detail)
            actions()
        }
        .panel(padding: 14)
    }

    private func sendButton(_ label: String) -> some View {
        Button(label) { state.sheet = .switchInvite }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(state.busy)
    }

    private var cancel: some View {
        Button("Cancel") { Task { await state.cancelSwitch() } }
            .buttonStyle(TextActionStyle(size: 14))
            .frame(minHeight: 40)
            .disabled(state.busy)
    }
}
