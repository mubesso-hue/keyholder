import SwiftUI

/// One person whose key you hold: their block, their week, and the quiet way
/// to end it. Requests are answered on the home screen, not here.
struct KeyDetailView: View {
    @EnvironmentObject private var state: AppState
    let keyID: UUID

    @State private var history: KeyHistory?
    @State private var renameTarget: Profile?
    @State private var confirmEnd = false
    @State private var confirmStop = false
    @State private var confirmHandBack = false
    @State private var choosingAllowance = false
    @State private var weekOpen = true

    private var held: HeldKey? { state.snapshot?.held.first { $0.id == keyID } }

    var body: some View {
        NightPage(trailing: held.map { AnyView(moreMenu($0)) }) {
            if let held {
                content(held)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    TitleText(String(localized: "This key has *ended*"), size: 40)
                    Button("Back") { if !state.path.isEmpty { state.path.removeLast() } }
                        .buttonStyle(SecondaryButtonStyle(onSky: true))
                }
                .padding(.top, 8)
            }
        }
        .renameAlert($renameTarget)
        .overlay {
            if state.busy {
                ProgressView().tint(Theme.text).controlSize(.large).onPanel()
                    .padding(22)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
            }
        }
        .task(id: state.snapshot?.serverTime) {
            if let held { history = await state.keyHistory(for: held) }
        }
    }

    private func moreMenu(_ held: HeldKey) -> some View {
        Menu {
            if held.block?.isActive == true {
                Button { state.sheet = .decide(held) } label: { Label("Give time…", systemImage: "clock") }
            }
            Button { renameTarget = held.profile } label: { Label("Rename…", systemImage: "pencil") }
            // While they're locked, the key first has to find someone new.
            Button(role: .destructive) {
                if held.block?.isActive == true { confirmHandBack = true } else { confirmStop = true }
            } label: {
                Label("Stop holding their key", systemImage: "xmark.circle")
            }
            .disabled(held.block?.isActive == true && !held.canHandBack(at: state.serverNow))
        } label: {
            SkyPixelArt(.more, scale: 2)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    // MARK: Layout

    @ViewBuilder
    private func content(_ held: HeldKey) -> some View {
        let block = held.block?.isActive == true ? held.block : nil
        let name = held.profile.displayName
        VStack(alignment: .leading, spacing: 24) {
            header(held, block: block)

            if let block, let endsAt = block.breakGlassEndsAt {
                emergencyBanner(held, endsAt: endsAt)
            }
            if block != nil, held.pendingRequest != nil || held.pendingAppChange != nil || held.pendingAllowance != nil
                || held.keySwitch?.isPending(at: state.serverNow) == true {
                waitingNote(name)
            }
            if let keySwitch = held.keySwitch, keySwitch.isAgreed(at: state.serverNow) {
                choosing(name, keySwitch)
                    .font(Theme.label)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .panel()
            }
            if block == nil {
                Text("When \(name) locks, you'll get a notification. Their requests show up on your home screen.")
                    .font(Theme.label)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .panel()
            }
            if let block {
                blockSection(held, block: block)
            }
            weekSection(held)
            bottomAction(held, block: block)
                .followsSky()
        }
        .padding(.top, 4)
        .padding(.bottom, NightSky.groundHeight)
    }

    // MARK: Header

    private func header(_ held: HeldKey, block: Block?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BearAvatar(size: 44, onSky: true)
                Text(held.profile.displayName)
                    .font(Theme.title(40))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Button { renameTarget = held.profile } label: {
                    SkyPixelArt(.edit, scale: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rename \(held.profile.displayName)")
            }
            .followsSky()
            TimelineView(.periodic(from: .now, by: 30)) { context in
                statusLine(held, block: block, now: context.date.addingTimeInterval(state.clockOffset))
            }
        }
    }

    private func statusLine(_ held: HeldKey, block: Block?, now: Date) -> some View {
        let text: String = {
            guard let block else {
                if let ended = history?.lastBlock?.endedAt {
                    return String(localized: "Not locked · last block ended \(Self.dayTime(ended))")
                }
                return String(localized: "Not locked")
            }
            if let focus = held.focusUntil, focus > now {
                return String(localized: "In a focus time · until \(focus.shortTime)")
            }
            if let until = block.unlockUntil, until > now {
                return String(localized: "Using their time · until \(until.shortTime)")
            }
            if !block.isAllExcept && block.credit > 0 {
                return String(localized: "Apps open · \(UnlockDuration.format(seconds: block.credit)) left, counted while used")
            }
            if !block.verified {
                let checked = RelativeDateTimeFormatter().localizedString(for: block.lastHeartbeatAt, relativeTo: now)
                return String(localized: "Locked · phone quiet, last checked in \(checked)")
            }
            return String(localized: "Locked since \(Self.since(block.startedAt))")
        }()
        return HStack(spacing: 8) {
            if block != nil { SkyPixelArt(.lock, scale: 2) }
            Text(text)
                .font(Theme.body)
                .foregroundStyle(block?.verified == false ? SkyInkStyle(tone: .allowance) : SkyInkStyle(tone: .muted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .followsSky()
    }

    // MARK: Notes

    private func emergencyBanner(_ held: HeldKey, endsAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                PixelArt(.emergency, scale: 2)
                Text(held.block?.endsForPlus == true
                     ? String(localized: "\(held.profile.displayName)'s Keyholder Plus has ended")
                     : String(localized: "\(held.profile.displayName) started an emergency unlock"))
                    .font(Theme.sans(15, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Countdown(until: endsAt, offset: state.clockOffset, prefix: String(localized: "Their block ends in "))
                .font(Theme.label)
                .foregroundStyle(.skyMuted)
            if held.block?.endsForPlus == true {
                Text("Unless they renew it. You still hold their key either way.")
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
            }
            Text("You can still give time, or end the block now.")
                .font(Theme.small)
                .foregroundStyle(.skyMuted)
        }
        .panel()
    }

    /// Something is waiting for an answer: point at the home screen.
    private func waitingNote(_ name: String) -> some View {
        Button {
            state.path = []
        } label: {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.allowance).frame(width: 6, height: 6)
                Text("\(name) is waiting for your answer")
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(.skyText)
                Spacer(minLength: 4)
                Text("Answer on home").font(Theme.sans(14, .medium)).foregroundStyle(Theme.accent)
            }
            .panel(padding: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Their block and the week

    private func blockSection(_ held: HeldKey, block: Block) -> some View {
        let mutual = state.snapshot?.keyholder?.profile.id == held.profile.id
        let allowance = block.allowance
        return PanelSection(String(localized: "Their block")) {
            InfoRow(String(localized: "Blocking"), blockingText(block))
            RowDivider()
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Daily allowance").font(Theme.body).foregroundStyle(.skyMuted)
                    Text(allowance.summary)
                        .font(Theme.sans(15, .semibold))
                }
                Spacer()
                Button("Change") { choosingAllowance = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(state.busy)
            }
            .padding(.vertical, 12)
            .sheet(isPresented: $choosingAllowance) {
                NavigationStack {
                    AllowanceScheduleEditor(
                        initial: allowance,
                        footer: (block.isAllExcept
                                 ? String(localized: "Minutes a day on the apps \(held.profile.displayName) chose for it.")
                                 : String(localized: "Minutes a day, shared by all the apps \(held.profile.displayName) blocks."))
                            + " " + String(localized: "Weekends can have their own amount, or each day its own. It counts what they've already used today, and they're told right away.")
                    ) { new in
                        Task { await state.setAllowance(for: held, schedule: new) }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosingAllowance = false } }
                    }
                }
                .nightSheet()
                .presentationDetents([.medium, .large])
            }
            if block.credit > 0 {
                RowDivider()
                InfoRow(block.isAllExcept ? String(localized: "Time saved") : String(localized: "Time left to use"),
                        UnlockDuration.format(seconds: block.credit))
            }
            RowDivider()
            InfoRow(String(localized: "Emergency unlock wait"), String(localized: "\(block.coolingOffHours) hours"))
            RowDivider()
            InfoRow(String(localized: "Pact"), mutual ? String(localized: "You hold each other's keys") : String(localized: "You hold their key"))
        }
    }

    private func weekSection(_ held: HeldKey) -> some View {
        PanelSection(String(localized: "This week")) {
            if let history {
                let items = Self.items(from: history, name: held.profile.displayName)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { weekOpen.toggle() }
                } label: {
                    HStack(alignment: .center) {
                        weekStat("\(history.requests)", history.requests == 1 ? String(localized: "request") : String(localized: "requests"))
                        weekStat("\(history.given)", String(localized: "given"))
                        weekStat(history.unlockedMinutes > 0 ? UnlockDuration.format(minutes: history.unlockedMinutes) : "0",
                                 String(localized: "time given"))
                        PixelArt(.chevronDown, scale: 2)
                            .rotationEffect(.degrees(weekOpen ? 180 : 0))
                    }
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(weekOpen ? String(localized: "Hides the list") : String(localized: "Shows the list"))

                if weekOpen {
                    if items.isEmpty {
                        RowDivider()
                        Text("Nothing else this week.")
                            .font(Theme.label)
                            .foregroundStyle(.skyMuted)
                            .padding(.vertical, 14)
                    }
                    ForEach(items) { item in
                        RowDivider()
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(Theme.body)
                                Text(Self.dayTime(item.date)).font(Theme.sans(12)).foregroundStyle(.skyMuted)
                            }
                            Spacer()
                            Text(item.outcome)
                                .font(Theme.sans(14, item.waiting ? .semibold : .regular))
                                .foregroundStyle(item.waiting ? Theme.allowance : Theme.muted)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 10)
                    }
                }
            } else {
                ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 20)
            }
        }
    }

    private func weekStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.sans(20, .medium)).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(Theme.sans(12)).foregroundStyle(.skyMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A key being handed back is let go of when its 7 days end.
    private func choosing(_ name: String, _ keySwitch: KeySwitch) -> Text {
        if keySwitch.isHandedBack, let expiresAt = keySwitch.expiresAt {
            return Text("\(name) is choosing a new keyholder. You keep the key until someone accepts, \(expiresAt.deadline(from: state.serverNow)) at the latest.")
        }
        return Text("\(name) is choosing a new keyholder. You keep the key until someone accepts.")
    }

    @ViewBuilder
    private func bottomAction(_ held: HeldKey, block: Block?) -> some View {
        VStack(spacing: 4) {
            if block != nil {
                if held.canHandBack(at: state.serverNow) {
                    Button("Stop holding their key") { confirmHandBack = true }
                        .buttonStyle(TextActionStyle(color: Theme.text))
                        .frame(minHeight: 44)
                        .disabled(state.busy)
                    Text("They stay locked and keep their streak. You hold it until someone new accepts, for 7 days at most.")
                        .font(Theme.sans(12))
                        .foregroundStyle(.skyMuted)
                        .padding(.bottom, 10)
                }
                Button("End their block") { confirmEnd = true }
                    .buttonStyle(TextActionStyle(color: Theme.danger))
                    .frame(minHeight: 44)
                    .disabled(state.busy)
                Text("Resets their streak. Their record is kept.")
                    .font(Theme.sans(12))
                    .foregroundStyle(.skyMuted)
            } else {
                Button("Stop holding their key") { confirmStop = true }
                    .buttonStyle(TextActionStyle(color: Theme.danger))
                    .frame(minHeight: 44)
                    .disabled(state.busy)
                Text("They'll need a new keyholder before they can lock.")
                    .font(Theme.sans(12))
                    .foregroundStyle(.skyMuted)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .confirmationDialog("Stop holding \(held.profile.displayName)'s key?", isPresented: $confirmHandBack, titleVisibility: .visible) {
            Button("Stop holding") { Task { await state.handBack(held.key) } }
        } message: {
            Text.stopHolding(whileLocked: held.profile.displayName)
        }
        .confirmationDialog("End \(held.profile.displayName)'s block?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End block", role: .destructive) { Task { await end(held) } }
        } message: {
            Text("Their streak resets. Their record is kept.")
        }
        .confirmationDialog("Stop holding \(held.profile.displayName)'s key?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop holding", role: .destructive) {
                Task {
                    await state.endKey(held.key)
                    if !state.path.isEmpty { state.path.removeLast() }
                }
            }
        }
    }

    // MARK: Actions

    private func end(_ held: HeldKey) async {
        if let request = held.pendingRequest {
            await state.decide(request, decision: .approvedEnd)
        } else {
            await state.holderUnlock(held, decision: .approvedEnd)
        }
    }

    private func blockingText(_ block: Block) -> String {
        let websites = block.websiteCount ?? 0
        if block.isAllExcept {
            let apps = AppChange.everythingExcept(block.allowedCount ?? 0)
            return websites > 0 ? String(localized: "\(apps), plus \(AppChange.websites(websites))") : apps
        }
        return AppChange.describe(apps: block.appCount, categories: block.categoryCount, websites: websites)
    }

    // MARK: History items

    struct Item: Identifiable {
        /// Stable across refreshes, so rows don't flash as data reloads.
        var id: String { "\(date.timeIntervalSince1970)|\(title)|\(outcome)" }
        let date: Date
        let title: String
        let outcome: String
        var waiting = false
    }

    static func items(from history: KeyHistory, name: String) -> [Item] {
        var items: [Item] = []
        for r in history.requestsList {
            let unasked = r.decidedAt != nil && r.decidedAt == r.createdAt
            if r.isAppChange {
                let title = (r.change?.request ?? String(localized: "change apps")).capitalizedFirst
                items.append(Item(date: r.createdAt, title: title, outcome: outcome(r), waiting: r.status == .pending))
            } else if unasked {
                let given = r.approvedMinutes.map { UnlockDuration.format(minutes: $0) }
                let title: String = r.decision == .approvedEnd ? String(localized: "You ended the block")
                    : given.map { String(localized: "You gave \($0)") } ?? String(localized: "You gave time")
                items.append(Item(date: r.createdAt, title: title, outcome: String(localized: "Unasked")))
            } else {
                let asked = r.requestedMinutes.map { String(localized: "Asked for \(UnlockDuration.format(minutes: $0))") } ?? String(localized: "Asked for time")
                items.append(Item(date: r.createdAt, title: asked, outcome: outcome(r), waiting: r.status == .pending))
            }
        }
        for b in history.blocks {
            items.append(Item(date: b.startedAt, title: String(localized: "Locked"), outcome: lockedSummary(b)))
            if let ended = b.endedAt {
                items.append(Item(date: ended, title: String(localized: "Block ended"), outcome: endedReason(b.endedReason)))
            }
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(8))
    }

    private static func outcome(_ r: UnlockRequest) -> String {
        switch r.status {
        case .pending: return String(localized: "Waiting")
        case .denied: return String(localized: "You said no")
        case .cancelled: return String(localized: "Withdrawn")
        case .expired: return String(localized: "Expired")
        case .approved:
            if r.isAppChange { return String(localized: "Approved") }
            if r.decision == .approvedEnd { return String(localized: "You ended the block") }
            return r.approvedMinutes.map { String(localized: "Gave \(UnlockDuration.format(minutes: $0))") } ?? String(localized: "Gave time")
        }
    }

    private static func lockedSummary(_ b: HistoryBlock) -> String {
        if b.mode == BlockMode.allExcept.rawValue {
            return AppChange.everythingExcept(b.allowedCount ?? 0)
        }
        return AppChange.describe(apps: b.appCount ?? 0, categories: b.categoryCount ?? 0)
    }

    private static func endedReason(_ reason: BlockEndReason?) -> String {
        switch reason {
        case .holderEnded: return String(localized: "You ended it")
        case .breakGlass: return String(localized: "Emergency unlock")
        case .revoked: return String(localized: "Screen Time turned off")
        case .orphaned: return String(localized: "Pact ended")
        case .plusEnded: return String(localized: "Keyholder Plus ended")
        case .other, nil: return ""
        }
    }

    // MARK: Dates

    /// "Today, 14:02", "Yesterday, 21:40", "Mon, 12:10".
    static func dayTime(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today, \(date.shortTime)") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday, \(date.shortTime)") }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))), \(date.shortTime)"
    }

    /// "9:14" today, "Tue 9:14" this week, otherwise the date.
    static func since(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.shortTime }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 6 {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(date.shortTime)"
        }
        return date.shortDateTime
    }

    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

private extension String {
    /// "keep 2 more apps open" → "Keep 2 more apps open".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension Text {
    /// What happens to a running lock when its keyholder stops holding the key.
    static func stopHolding(whileLocked name: String) -> Text {
        Text("\(name) is told right away, stays locked and keeps their streak. You hold the key until someone new accepts it. If nobody has in 7 days, their lock ends. You can't take this back.")
    }
}
