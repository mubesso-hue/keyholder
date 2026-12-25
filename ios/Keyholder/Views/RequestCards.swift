import SwiftUI

/// Everything waiting for your answer, from everyone whose key you hold.
/// Requests are answered here on the home screen and nowhere else; tapping a
/// card's top row opens that person's page.
struct RequestCards: View {
    @EnvironmentObject private var state: AppState
    let held: [HeldKey]
    let now: Date

    /// Whether anything is waiting, so the tour's tip has something to point at.
    private var hasRequests: Bool {
        held.contains { $0.block?.isActive == true
            && ($0.pendingRequest != nil || $0.pendingAppChange != nil || $0.pendingAllowance != nil
                || $0.keySwitch?.isPending(at: now) == true) }
    }

    var body: some View {
        if hasRequests {
            cards.tourAnchor(.requestCard)
        }
    }

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(held) { item in
                // Requests only exist while their block is on.
                if item.block?.isActive == true {
                    if let request = item.pendingRequest {
                        timeCard(item, request: request)
                    }
                    if let change = item.pendingAppChange {
                        appChangeCard(item, change: change)
                    }
                    if let ask = item.pendingAllowance {
                        allowanceCard(item, ask: ask)
                    }
                    if let ask = item.keySwitch, ask.isPending(at: now) {
                        switchCard(item, ask: ask)
                    }
                }
            }
        }
    }

    // MARK: Cards

    private func timeCard(_ item: HeldKey, request: UnlockRequest) -> some View {
        let name = item.profile.displayName
        let main = request.requestedMinutes ?? 30
        let nth = item.requestsThisWeek
        return card(item,
                    title: request.requestedMinutes.map { String(localized: "\(name) is asking for \(UnlockDuration.format(minutes: $0))") }
                        ?? String(localized: "\(name) is asking for time"),
                    detail: ago(request.createdAt)
                        + (nth > 1 ? " · " + String(localized: "\(KeyDetailView.ordinal(nth)) request this week") : "")
                        + focusNote(item)) {
            Button("Give \(UnlockDuration.format(minutes: main))") {
                Task { await state.decide(request, decision: .approvedTimed, duration: .custom(main)) }
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        } others: {
            Button("Other") { state.sheet = .decide(item) }
                .buttonStyle(SecondaryButtonStyle())
            Button("Say no") { Task { await state.decide(request, decision: .denied) } }
                .buttonStyle(TextActionStyle(color: Theme.muted, size: 14, weight: .regular))
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
        }
    }

    private func appChangeCard(_ item: HeldKey, change: UnlockRequest) -> some View {
        let wanted = change.change?.request ?? String(localized: "change their blocked apps")
        let websites = change.change?.openedWebsites ?? 0
        let apps = (change.change?.openedApps ?? 0) + (change.change?.openedCategories ?? 0)
        let detail = websites == 0
            ? String(localized: "\(ago(change.createdAt)) · you see how many apps, not which")
            : apps == 0
                ? String(localized: "\(ago(change.createdAt)) · you see how many websites, not which")
                : String(localized: "\(ago(change.createdAt)) · you see how many, not which")
        return card(item,
                    title: String(localized: "\(item.profile.displayName) wants to \(wanted)"),
                    detail: detail) {
            Button("Approve") { Task { await state.decideAppChange(requestID: change.id, approve: true) } }
                .buttonStyle(PrimaryButtonStyle(compact: true))
        } others: {
            Button("Say no") { Task { await state.decideAppChange(requestID: change.id, approve: false) } }
                .buttonStyle(TextActionStyle(color: Theme.muted, size: 14, weight: .regular))
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
        }
    }

    private func allowanceCard(_ item: HeldKey, ask: AllowanceRequest) -> some View {
        let current = item.block?.allowance ?? AllowanceSchedule(minutes: 0)
        return card(item,
                    title: String(localized: "\(item.profile.displayName) wants \(ask.schedule.summary.lowercasedFirst)"),
                    detail: "\(ago(ask.createdAt)) · "
                        + (current.isOff ? String(localized: "no allowance now") : String(localized: "now \(current.summary.lowercasedFirst)"))) {
            Button("Approve") { Task { await state.decideAllowance(requestID: ask.id, approve: true) } }
                .buttonStyle(PrimaryButtonStyle(compact: true))
        } others: {
            Button("Say no") { Task { await state.decideAllowance(requestID: ask.id, approve: false) } }
                .buttonStyle(TextActionStyle(color: Theme.muted, size: 14, weight: .regular))
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
        }
    }

    /// Who they would choose isn't said: they may not know each other.
    private func switchCard(_ item: HeldKey, ask: KeySwitch) -> some View {
        card(item,
             title: String(localized: "\(item.profile.displayName) wants to switch keyholders"),
             detail: String(localized: "\(ago(ask.createdAt)) · you keep their key until someone new accepts")) {
            Button("Let them switch") { Task { await state.decideSwitch(id: ask.id, approve: true) } }
                .buttonStyle(PrimaryButtonStyle(compact: true))
        } others: {
            Button("Say no") { Task { await state.decideSwitch(id: ask.id, approve: false) } }
                .buttonStyle(TextActionStyle(color: Theme.muted, size: 14, weight: .regular))
                .padding(.horizontal, 10)
                .frame(minHeight: 40)
        }
    }

    /// " · in a focus time until 12:00": time given now starts when it ends.
    private func focusNote(_ item: HeldKey) -> String {
        guard let until = item.focusUntil, until > now else { return "" }
        return " · " + String(localized: "in a focus time until \(until.shortTime)")
    }

    // MARK: Pieces

    /// Avatar, yellow dot, what they ask, when; then the answers in a row, or
    /// the main one above the others where a row would cut its words.
    private func card<Main: View, Others: View>(_ item: HeldKey, title: String, detail: String,
                                                @ViewBuilder main: () -> Main,
                                                @ViewBuilder others: () -> Others) -> some View {
        let first = main()
        let rest = others()
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                state.path = [.key(item.id)]
            } label: {
                HStack(spacing: 10) {
                    BearAvatar(size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Rectangle().fill(Theme.allowance).frame(width: 6, height: 6)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                            Text(title)
                                .font(Theme.sans(14, .semibold))
                                .foregroundStyle(.skyText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(detail)
                            .font(Theme.sans(12))
                            .foregroundStyle(.skyMuted)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.skyMuted)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens \(item.profile.displayName)'s page")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    first
                    rest
                }
                VStack(spacing: 6) {
                    first
                    HStack(spacing: 6) { rest }
                }
            }
            .disabled(state.busy)
        }
        .panel(radius: 16, padding: 14)
    }

    /// "33 min ago".
    private func ago(_ date: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(date)))
        if seconds < 60 { return String(localized: "Just now") }
        if seconds < 3600 { return String(localized: "\(seconds / 60) min ago") }
        if seconds < 86_400 { return String(localized: "\(seconds / 3600) h ago") }
        return String(localized: "\(seconds / 86_400) d ago")
    }
}
