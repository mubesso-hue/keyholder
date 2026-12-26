import SwiftUI

/// Your own settings: the apps you block, your name, Screen Time, the
/// emergency unlock wait, and the people you're tied to.
struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @EnvironmentObject private var tour: TourController
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SceneMotion.choiceKey) private var sceneMotion = SceneMotion.Choice.followIPhone
    @EnvironmentObject private var sky: SkyClock

    @State private var name = ""
    @State private var choosingWait = false
    @State private var choosingApps = false
    @State private var renameTarget: Profile?
    /// Someone locked now, whose key is about to look for a new keyholder.
    @State private var handBackTarget: HeldKey?
    /// TestFlight builds show the habit test (HabitTestView).
    @State private var showsTests = false

    private var block: Block? { state.snapshot?.block?.isActive == true ? state.snapshot?.block : nil }
    private var isLocked: Bool { block != nil }
    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }

    var body: some View {
        NightPage {
            Text("Settings")
                .font(Theme.title(40))
                .accessibilityAddTraits(.isHeader)
                .followsSky()
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 24) {
                yourBlock
                PanelSection {
                    navRow(String(localized: "Statistics"), value: "", enabled: true) { state.path.append(.statistics) }
                }
                you
                screenTimeSection
                if let block { emergencyWait(block) }
                keyholderSection
                heldSection
                skySection
                if SceneMotion.showsSetting(reduceMotion: reduceMotion) { sceneMotionSection }
                accountSection
            }
            .padding(.top, 20)
            .padding(.bottom, NightSky.groundHeight)
        }
        .renameAlert($renameTarget)
        .onAppear { name = state.snapshot?.me.displayName ?? "" }
        .task { showsTests = await BuildChannel.showsTests() }
        .sheet(isPresented: $choosingApps) { YourAppsSheet() }
    }

    // MARK: Your block

    /// Choosing your own apps. Not locked: the picks are used the next time you
    /// lock. Locked: blocking more works right away, opening up needs an OK.
    @ViewBuilder
    private var yourBlock: some View {
        if state.lockedByAnotherAccount {
            PanelSection(String(localized: "Your block"), footer: String(localized: "This iPhone is locked under another Keyholder account. You can choose your own apps once that block has ended.")) {
                Text("Not available right now")
                    .font(Theme.sans(16))
                    .foregroundStyle(Theme.disabled)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            .tourAnchor(.yourBlock)
        } else if screenTime.isAuthorized {
            PanelSection(String(localized: "Your block"), footer: isLocked
                         ? String(localized: "Blocking more works right away. Opening anything up needs \(holder)'s OK.")
                         : String(localized: "These are blocked the next time you lock. Apple keeps your choices on this phone.")) {
                navRow(isLocked ? String(localized: "Blocked apps") : String(localized: "Apps to block"), value: blockedSummary, enabled: true) {
                    if isLocked { state.sheet = .editApps } else { choosingApps = true }
                }
                RowDivider()
                navRow(isLocked ? String(localized: "Blocked websites") : String(localized: "Websites to block"),
                       value: websitesSummary, enabled: true) { state.sheet = .websites }
                if isLocked {
                    RowDivider()
                    navRow(String(localized: "Daily allowance"), value: allowanceSummary, enabled: true) { state.sheet = .allowance }
                }
                RowDivider()
                navRow(String(localized: "Focus times"), value: focusSummary, enabled: true) { state.sheet = .focus }
            }
            .tourAnchor(.yourBlock)
        } else {
            PanelSection(String(localized: "Your block"), footer: String(localized: "Keyholder blocks apps through Apple's Screen Time. Your keyholder never sees which apps you pick.")) {
                actionRow(String(localized: "Allow Screen Time access")) { Task { await screenTime.requestAuthorization() } }
            }
            .tourAnchor(.yourBlock)
        }
    }

    private var blockedSummary: String {
        guard let block else {
            if screenTime.mode == .allExcept {
                return allExcept(screenTime.allowedCount)
            }
            let c = screenTime.selectionCounts
            return c.apps + c.categories == 0 ? String(localized: "Choose…") : AppChange.describe(apps: c.apps, categories: c.categories)
        }
        if block.isAllExcept {
            return allExcept(block.allowedCount ?? 0)
        }
        return AppChange.describe(apps: block.appCount, categories: block.categoryCount)
    }

    /// "All except 6 apps", or "Every app" when nothing is kept open.
    private func allExcept(_ n: Int) -> String {
        switch n {
        case 0: return String(localized: "Every app")
        case 1: return String(localized: "All except \(n) app")
        default: return String(localized: "All except \(n) apps")
        }
    }

    private var websitesSummary: String {
        let n = screenTime.websites.count
        if n == 0 { return isLocked ? String(localized: "None") : String(localized: "Choose…") }
        return AppChange.websites(n)
    }

    private var allowanceSummary: String {
        SharedStore.allowanceSchedule.summary
    }

    private var focusSummary: String {
        FocusText.summary(state.snapshot?.me.focusSchedule ?? SharedStore.focusSchedule)
    }

    // MARK: You and Screen Time

    private var you: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return PanelSection(String(localized: "You")) {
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
        PanelSection(String(localized: "Screen Time")) {
            HStack {
                Text("Access").font(Theme.sans(16))
                Spacer()
                Rectangle()
                    .fill(screenTime.isAuthorized ? Theme.success : Theme.danger)
                    .frame(width: 6, height: 6)
                Text(screenTime.isAuthorized ? String(localized: "Allowed") : String(localized: "Not allowed"))
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(screenTime.isAuthorized ? Theme.success : Theme.danger)
            }
            .frame(minHeight: 50)
            if !screenTime.isAuthorized {
                RowDivider()
                actionRow(String(localized: "Allow Screen Time access")) { Task { await screenTime.requestAuthorization() } }
            }
        }
    }

    // MARK: Emergency unlock wait

    private func emergencyWait(_ block: Block) -> some View {
        let longer = [24, 48, 72].filter { $0 > block.coolingOffHours }
        return PanelSection(String(localized: "Emergency unlock wait"), footer: String(localized: "It can only get longer while you're locked.")) {
            HStack {
                Text("Cooling-off").font(Theme.sans(16))
                Spacer()
                Text("\(block.coolingOffHours) hours").font(Theme.sans(15, .semibold))
            }
            .frame(minHeight: 50)
            RowDivider()
            navRow(String(localized: "Lengthen"), value: "", enabled: !longer.isEmpty && !state.busy, accent: true) { choosingWait = true }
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
            PanelSection(String(localized: "Your keyholder"), footer: keyholderFooter) {
                FittedRow {
                    Text(keyholder.profile.displayName).font(Theme.sans(16))
                } trailing: {
                    Button("Rename") { renameTarget = keyholder.profile }
                        .buttonStyle(TextActionStyle())
                }
                .frame(minHeight: 50)
                RowDivider()
                navRow(String(localized: "Switch keyholder"), value: switchSummary,
                       enabled: !state.busy && !lockIsEnding && !state.lockedByAnotherAccount, accent: true) { openSwitch() }
                if !isLocked {
                    RowDivider()
                    actionRow(String(localized: "Remove keyholder"), color: Theme.danger) { Task { await state.endKey(keyholder.key) } }
                        .disabled(state.busy)
                }
            }
        }
    }

    /// An emergency unlock, or the wait after Keyholder Plus: no switching during either.
    private var lockIsEnding: Bool { block?.isBreakingGlass == true }

    private var keyholderFooter: String? {
        guard isLocked else { return nil }
        return lockIsEnding ? String(localized: "You can't switch keyholders while your lock is ending.")
                            : String(localized: "You stay locked while you switch.")
    }

    /// Where the switch stands, if one is going on.
    private var switchSummary: String {
        switch switchNote {
        case .waiting, .sent: return String(localized: "Waiting…")
        case .agreed, .handedBack: return String(localized: "Choose who's next")
        case .refused, .unanswered, .ranOut, .done, nil: return ""
        }
    }

    private var switchNote: KeySwitch.Note? {
        state.snapshot?.mySwitch?.note(isLocked: isLocked, at: state.serverNow)
    }

    private func openSwitch() {
        switch switchNote {
        // Its card on the home page has the way to withdraw it.
        case .waiting: state.path = []
        case .agreed, .handedBack, .sent: state.sheet = .switchInvite
        case .refused, .unanswered, .ranOut, .done, nil: state.sheet = .switchKeyholder
        }
    }

    @ViewBuilder
    private var heldSection: some View {
        if let held = state.snapshot?.held, !held.isEmpty {
            PanelSection(String(localized: "Keys in your hand")) {
                ForEach(Array(held.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { RowDivider() }
                    FittedRow {
                        Text(item.profile.displayName).font(Theme.sans(16))
                    } trailing: {
                        HStack(spacing: 16) {
                            Button("Rename") { renameTarget = item.profile }
                                .buttonStyle(TextActionStyle())
                            Button("Stop holding") {
                                if item.block?.isActive == true { handBackTarget = item }
                                else { Task { await state.endKey(item.key) } }
                            }
                            .buttonStyle(TextActionStyle(color: Theme.danger))
                            .disabled(state.busy || (item.block?.isActive == true && !item.canHandBack(at: state.serverNow)))
                        }
                        .frame(minHeight: 30)
                    }
                    .frame(minHeight: 50)
                }
            }
            .confirmationDialog("Stop holding \(handBackTarget?.profile.displayName ?? "")'s key?",
                                isPresented: Binding { handBackTarget != nil } set: { if !$0 { handBackTarget = nil } },
                                titleVisibility: .visible, presenting: handBackTarget) { item in
                Button("Stop holding") { Task { await state.handBack(item.key) } }
            } message: { item in
                Text.stopHolding(whileLocked: item.profile.displayName)
            }
        }
    }

    // MARK: Sky

    /// Day and night: following the sun, or one of them all the time.
    private var skySection: some View {
        PanelSection(String(localized: "Sky"), footer: skyFooter) {
            VStack(spacing: 8) {
                skyChip(.automatic)
                // The times of day, in the order they come, two to a row.
                HStack(spacing: 8) { skyChip(.dawn); skyChip(.morning) }
                HStack(spacing: 8) { skyChip(.midday); skyChip(.afternoon) }
                HStack(spacing: 8) { skyChip(.sunset); skyChip(.night) }
            }
            .padding(.vertical, 12)
            if sky.mode == .automatic {
                RowDivider()
                Toggle(isOn: Binding(get: { sky.followsLocation }, set: { sky.setFollowsLocation($0) })) {
                    Text("Match my exact sunset")
                        .font(Theme.sans(16))
                        .foregroundStyle(Theme.text)
                        .padding(.vertical, 8)
                }
                .tint(Theme.accent)
                .frame(minHeight: 50)
            }
        }
    }

    private func skyChip(_ mode: SkyMode) -> some View {
        ChoiceChip(label: mode.label, selected: sky.mode == mode, idle: Theme.night) { sky.setMode(mode) }
    }

    private var skyFooter: String {
        switch sky.mode {
        case .dawn: return String(localized: "A dawn sky, all the time.")
        case .morning: return String(localized: "A morning sky, all the time.")
        case .midday: return String(localized: "A clear midday sky, all the time.")
        case .afternoon: return String(localized: "An afternoon sky, all the time.")
        case .sunset: return String(localized: "A sunset sky, all the time.")
        case .night: return String(localized: "A night sky, all the time.")
        case .automatic:
            if sky.locationRefused {
                return String(localized: "Location is off for Keyholder, so the sky follows your time zone. You can allow it in the Settings app.")
            }
            return sky.followsLocation
                ? String(localized: "Uses your approximate location to time dawn and sunset. It stays on this iPhone.")
                : String(localized: "Dawn, day, sunset and night follow the sun in your time zone's main city.")
        }
    }

    /// Only while Reduce Motion is on: the bear, the owl and the birds can
    /// move here anyway. The same choice as the note on Home.
    private var sceneMotionSection: some View {
        PanelSection(String(localized: "Animations"),
                     footer: String(localized: "Reduce Motion is on in your iPhone's settings. This lets the bear, the owl and the birds move in Keyholder anyway.")) {
            Toggle(isOn: Binding(get: { sceneMotion == .always },
                                 set: { sceneMotion = $0 ? .always : .followIPhone })) {
                Text("Let the scene move")
                    .font(Theme.sans(16))
                    .foregroundStyle(Theme.text)
                    .padding(.vertical, 8)
            }
            .tint(Theme.accent)
            .frame(minHeight: 50)
        }
    }

    /// The account page, the app's language, and the tour again for anyone
    /// who wants it.
    private var accountSection: some View {
        PanelSection(footer: String(localized: "Keyholder speaks English and French. Tap Language to choose one in your iPhone's Settings. If it isn't listed there, add the language in General › Language & Region first.")) {
            navRow(String(localized: "Account"), value: state.snapshot?.me.displayName ?? "", enabled: true) {
                state.path.append(.account)
            }
            .tourAnchor(.account)
            RowDivider()
            // iOS keeps each app's language in its own Settings page, which
            // also restarts the app in the new language. Each name is written
            // in its own language, so it can be found whatever is showing now.
            navRow(String(localized: "Language"), value: appLanguageName, enabled: true) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            RowDivider()
            navRow(String(localized: "Report a bug or suggest an idea"), value: "", enabled: true) {
                state.path.append(.feedback)
            }
            RowDivider()
            actionRow(String(localized: "Show the tour again")) {
                guard let snapshot = state.snapshot else { return }
                tour.replay(snapshot: snapshot, showSubscription: snapshot.access?.enforced == true)
            }
            if showsTests {
                RowDivider()
                // TestFlight only, English only: not a feature.
                navRow("Habit test (TestFlight)", value: "", enabled: true) {
                    state.path.append(.habitTest)
                }
            }
        }
    }

    /// The language the app is showing, in that language.
    private var appLanguageName: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("fr") == true ? "Français" : "English"
    }

    // MARK: Rows

    /// "Label ........ value ›": opens something.
    private func navRow(_ label: String, value: String, enabled: Bool, accent: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                FittedRow {
                    Text(label)
                        .font(Theme.sans(16))
                        .foregroundStyle(enabled ? (accent ? Theme.accent : Theme.text) : Theme.disabled)
                } trailing: {
                    if !value.isEmpty {
                        Text(value)
                            .font(Theme.body)
                            .foregroundStyle(enabled ? Theme.muted : Theme.disabled)
                    }
                }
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
                .multilineTextAlignment(.leading)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        }
        .buttonStyle(TextActionStyle(color: color, size: 16, weight: .regular))
    }
}
