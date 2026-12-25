import SwiftUI

/// "Keys in your hand": one card per person whose key you hold. Status only;
/// requests are answered on the home screen.
struct KeysView: View {
    @EnvironmentObject private var state: AppState
    @State private var renameTarget: Profile?

    private var held: [HeldKey] { state.snapshot?.held ?? [] }

    var body: some View {
        NightPage {
            TitleText(String(localized: "Keys in your *hand*"))
                .padding(.top, 8)
            Text(held.isEmpty
                 ? String(localized: "You aren't holding anyone's key yet.\nInvite someone, or enter their code.")
                 : String(localized: "Someone trusts you with their time.\nBe kind, be firm."))
                .font(Theme.body)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .followsSky()
                .padding(.top, 8)

            Spacer(minLength: 32)

            TimelineView(.periodic(from: .now, by: 30)) { context in
                let now = context.date.addingTimeInterval(state.clockOffset)
                VStack(spacing: 10) {
                    ForEach(held) { item in
                        card(item, now: now)
                    }
                }
            }

            HStack(spacing: 14) {
                Button("Invite someone") { state.sheet = .invite }
                Rectangle().fill(.skyMuted).frame(width: 4, height: 4).accessibilityHidden(true)
                Button("Enter a code") { state.sheet = .accept(code: nil) }
            }
            .buttonStyle(TextActionStyle(color: Theme.text, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .followsSky()
            .tourAnchor(.invite)
            .padding(.top, 20)
            // Clear of the ground strip.
            .padding(.bottom, NightSky.groundHeight)
        }
        .renameAlert($renameTarget)
    }

    private func card(_ item: HeldKey, now: Date) -> some View {
        let block = item.block?.isActive == true ? item.block : nil
        let allowance = block?.allowance ?? AllowanceSchedule(minutes: 0)
        return Button {
            state.path.append(.key(item.id))
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    BearAvatar(size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.profile.displayName)
                            .font(Theme.sans(17, .semibold))
                            .foregroundStyle(.skyText)
                            .lineLimit(1)
                        status(item, block: block, now: now)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.skyMuted)
                        .accessibilityHidden(true)
                }
                if !allowance.isOff {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Daily allowance").font(Theme.label).foregroundStyle(.skyMuted)
                        Spacer()
                        Text(allowance.summary)
                            .font(Theme.sans(14, .semibold))
                            .foregroundStyle(.skyText)
                    }
                }
            }
            .panel(radius: 18, padding: 18)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { renameTarget = item.profile } label: { Label("Rename…", systemImage: "pencil") }
        }
    }

    /// "Locked", "Using time · until 15:42", "Not locked", or that they're asking.
    @ViewBuilder
    private func status(_ item: HeldKey, block: Block?, now: Date) -> some View {
        let waiting = block != nil
            && (item.pendingRequest != nil || item.pendingAppChange != nil || item.pendingAllowance != nil
                || item.keySwitch?.isPending(at: now) == true)
        HStack(spacing: 6) {
            if waiting {
                Rectangle().fill(Theme.allowance).frame(width: 6, height: 6)
                Text(item.pendingRequest != nil ? String(localized: "Asking for time") : String(localized: "Waiting for your answer"))
                    .foregroundStyle(Theme.allowance)
            } else if let block {
                PixelArt(.lock, scale: 1.5)
                Text(lockText(block, now: now))
            } else {
                Text("Not locked")
            }
        }
        .font(Theme.label)
        .foregroundStyle(.skyMuted)
    }

    private func lockText(_ block: Block, now: Date) -> String {
        if block.isTemporarilyUnlocked(at: now), let until = block.unlockUntil {
            return String(localized: "Using time · until \(until.shortTime)")
        }
        if !block.isAllExcept && block.credit > 0 {
            return String(localized: "Apps open · \(UnlockDuration.format(seconds: block.credit)) left")
        }
        if block.endsForPlus { return String(localized: "Locked · Keyholder Plus ended") }
        if block.breakGlassEndsAt != nil { return String(localized: "Locked · emergency unlock started") }
        return block.verified ? String(localized: "Locked") : String(localized: "Locked · phone quiet")
    }
}
