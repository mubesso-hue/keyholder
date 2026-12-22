import SwiftUI

/// Your own settings: the apps you block, your name, Screen Time, the
/// emergency unlock wait, and the people you're tied to.
struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @EnvironmentObject private var tour: TourController
    @EnvironmentObject private var sky: SkyClock

    @State private var name = ""
    @State private var choosingWait = false
    @State private var choosingApps = false
    @State private var renameTarget: Profile?

    private var block: Block? { state.snapshot?.block?.isActive == true ? state.snapshot?.block : nil }
    private var isLocked: Bool { block != nil }
    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? "your keyholder" }

    var body: some View {
        NightPage {
            Text("Settings")
                .font(Theme.title(40))
                .accessibilityAddTraits(.isHeader)
                .followsSky()
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 24) {
                yourBlock
                you
                screenTimeSection
                if let block { emergencyWait(block) }
                keyholderSection
                heldSection
                skySection
                accountSection
            }
            .padding(.top, 20)
            .padding(.bottom, NightSky.groundHeight)
        }
        .renameAlert($renameTarget)
        .onAppear { name = state.snapshot?.me.displayName ?? "" }
        .sheet(isPresented: $choosingApps) { YourAppsSheet() }
    }

    // MARK: Your block

    /// Choosing your own apps. Not locked: the picks are used the next time you
    /// lock. Locked: blocking more works right away, opening up needs an OK.
    @ViewBuilder
    private var yourBlock: some View {
        if state.lockedByAnotherAccount {
            PanelSection("Your block", footer: "This iPhone is locked under another Keyholder account. You can choose your own apps once that block has ended.") {
                Text("Not available right now")
                    .font(Theme.sans(16))
                    .foregroundStyle(Theme.disabled)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            .tourAnchor(.yourBlock)
        } else if screenTime.isAuthorized {
            PanelSection("Your block", footer: isLocked
                         ? "Blocking more works right away. Opening anything up needs \(holder)'s OK."
                         : "These are blocked the next time you lock. Apple keeps your choices on this phone.") {
                navRow(isLocked ? "Blocked apps" : "Apps to block", value: blockedSummary, enabled: true) {
                    if isLocked { state.sheet = .editApps } else { choosingApps = true }
                }
                if isLocked {
                    RowDivider()
                    navRow("Daily allowance", value: allowanceSummary, enabled: true) { state.sheet = .allowance }
                }
            }
            .tourAnchor(.yourBlock)
        } else {
            PanelSection("Your block", footer: "Keyholder blocks apps through Apple's Screen Time. Your keyholder never sees which apps you pick.") {
                actionRow("Allow Screen Time access") { Task { await screenTime.requestAuthorization() } }
            }
            .tourAnchor(.yourBlock)
        }
    }

    private var blockedSummary: String {
        guard let block else {
            if screenTime.mode == .allExcept {
                let n = screenTime.allowedCount
                return "All except \(n) \(n == 1 ? "app" : "apps")"
            }
            let c = screenTime.selectionCounts
            return c.apps + c.categories == 0 ? "Choose…" : AppChange.describe(apps: c.apps, categories: c.categories)
        }
        if block.isAllExcept {
            let n = block.allowedCount ?? 0
            return "All except \(n) \(n == 1 ? "app" : "apps")"
        }
        return AppChange.describe(apps: block.appCount, categories: block.categoryCount)
    }

    private var allowanceSummary: String {
        SharedStore.allowanceSchedule.summary
    }

    // MARK: You and Screen Time

    private var you: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return PanelSection("You") {
            HStack(spacing: 12) {
                TextField("Name", text: $name)
                    .font(Theme.sans(16))
                    .foregroundStyle(.skyText)
                    .submitLabel(.done)
                Button("Save") { Task { await state.updateDisplayName(name) } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(trimmed.isEmpty || name == state.snapshot?.me.displayName || state.busy)
            }
            .padding(.vertical, 8)
        }
    }

    private var screenTimeSection: some View {
        PanelSection("Screen Time") {
            HStack {
                Text("Access").font(Theme.sans(16))
                Spacer()
                Rectangle()
                    .fill(screenTime.isAuthorized ? Theme.success : Theme.danger)
                    .frame(width: 6, height: 6)
                Text(screenTime.isAuthorized ? "Allowed" : "Not allowed")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(screenTime.isAuthorized ? Theme.success : Theme.danger)
            }
            .frame(minHeight: 50)
            if !screenTime.isAuthorized {
                RowDivider()
                actionRow("Allow Screen Time access") { Task { await screenTime.requestAuthorization() } }
            }
        }
    }

    // MARK: Emergency unlock wait

    private func emergencyWait(_ block: Block) -> some View {
        let longer = [24, 48, 72].filter { $0 > block.coolingOffHours }
        return PanelSection("Emergency unlock wait", footer: "It can only get longer while you're locked.") {
            HStack {
                Text("Cooling-off").font(Theme.sans(16))
                Spacer()
                Text("\(block.coolingOffHours) hours").font(Theme.sans(15, .semibold))
            }
            .frame(minHeight: 50)
            RowDivider()
            navRow("Lengthen", value: "", enabled: !longer.isEmpty && !state.busy, accent: true) { choosingWait = true }
                .confirmationDialog("Lengthen the wait", isPresented: $choosingWait, titleVisibility: .visible) {
                    ForEach(longer, id: \.self) { hours in
                        Button("\(hours) hours") { Task { await state.lengthenCoolingOff(hours: hours) } }
                    }
                } message: {
                    Text("Now \(block.coolingOffHours) hours. You can't shorten it again while locked.")
                }
        }
    }

    // MARK: People

    @ViewBuilder
    private var keyholderSection: some View {
        if let keyholder = state.snapshot?.keyholder {
            PanelSection("Your keyholder",
                         footer: isLocked ? "You can't remove your keyholder while locked." : nil) {
                HStack {
                    Text(keyholder.profile.displayName).font(Theme.sans(16))
                    Spacer()
                    Button("Rename") { renameTarget = keyholder.profile }
                        .buttonStyle(TextActionStyle())
                }
                .frame(minHeight: 50)
                RowDivider()
                actionRow("Remove keyholder", color: Theme.danger) { Task { await state.endKey(keyholder.key) } }
                    .disabled(isLocked || state.busy)
            }
        }
    }

    @ViewBuilder
    private var heldSection: some View {
        if let held = state.snapshot?.held, !held.isEmpty {
            PanelSection("Keys in your hand") {
                ForEach(Array(held.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { RowDivider() }
                    HStack(spacing: 16) {
                        Text(item.profile.displayName).font(Theme.sans(16)).lineLimit(1)
                        Spacer()
                        Button("Rename") { renameTarget = item.profile }
                            .buttonStyle(TextActionStyle())
                        Button("Stop holding") { Task { await state.endKey(item.key) } }
                            .buttonStyle(TextActionStyle(color: Theme.danger))
                            .disabled(item.block?.isActive == true || state.busy)
                    }
                    .frame(minHeight: 50)
                }
            }
        }
    }

    // MARK: Sky

    /// Day and night: following the sun, or one of them all the time.
    private var skySection: some View {
        PanelSection("Sky", footer: skyFooter) {
            HStack(spacing: 8) {
                ForEach(SkyMode.allCases) { mode in
                    ChoiceChip(label: mode.label, selected: sky.mode == mode, idle: Theme.night) { sky.setMode(mode) }
                }
            }
            .padding(.vertical, 12)
            if sky.mode == .automatic {
                RowDivider()
                Toggle(isOn: Binding(get: { sky.followsLocation }, set: { sky.setFollowsLocation($0) })) {
                    Text("Match my exact sunset")
                        .font(Theme.sans(16))
                        .foregroundStyle(Theme.text)
                }
                .tint(Theme.accent)
                .frame(minHeight: 50)
            }
        }
    }

    private var skyFooter: String {
        switch sky.mode {
        case .night: return "The night sky, all day."
        case .day: return "A clear midday sky, all the time."
        case .automatic:
            if sky.locationRefused {
                return "Location is off for Keyholder, so the sky follows your time zone. You can allow it in the Settings app."
            }
            return sky.followsLocation
                ? "Uses your approximate location to time dawn and sunset. It stays on this iPhone."
                : "Dawn, day, sunset and night follow the sun in your time zone's main city."
        }
    }

    /// The account page, and the tour again for anyone who wants it.
    private var accountSection: some View {
        PanelSection {
            navRow("Account", value: state.snapshot?.me.displayName ?? "", enabled: true) {
                state.path.append(.account)
            }
            .tourAnchor(.account)
            RowDivider()
            actionRow("Show the tour again") {
                guard let snapshot = state.snapshot else { return }
                tour.replay(snapshot: snapshot, showSubscription: snapshot.access?.enforced == true)
            }
        }
    }

    // MARK: Rows

    /// "Label ........ value ›": opens something.
    private func navRow(_ label: String, value: String, enabled: Bool, accent: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label)
                    .font(Theme.sans(16))
                    .foregroundStyle(enabled ? (accent ? Theme.accent : Theme.text) : Theme.disabled)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(value)
                    .font(Theme.body)
                    .foregroundStyle(enabled ? Theme.muted : Theme.disabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(enabled ? Theme.muted : Theme.disabled)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// A whole row that acts: "Sign out", "Remove keyholder".
    private func actionRow(_ label: String, color: Color = Theme.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        }
        .buttonStyle(TextActionStyle(color: color, size: 16, weight: .regular))
    }
}
