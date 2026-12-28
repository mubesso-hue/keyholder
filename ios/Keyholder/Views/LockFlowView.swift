import SwiftUI
import FamilyControls

/// Lock in six steps under the night sky: how to lock → which apps →
/// which websites → focus times → daily allowance → emergency unlock wait,
/// with a summary right above Lock.
struct LockFlowView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @Environment(\.dismiss) private var dismiss

    enum Step: Int, CaseIterable { case mode, apps, websites, focus, allowance, wait }

    @State private var step: Step = .mode
    @State private var coolingOffHours = 24
    @State private var denyAppRemoval = false
    @State private var choosingAllowanceApps = false
    @State private var showingPaywall = false
    @State private var lockAfterPaywall = false
    /// Focus times as chosen here, saved at Lock. Starts from the ones in force.
    @State private var focus: FocusSchedule = SharedStore.focusSchedule.isActiveSetting ? SharedStore.focusSchedule : .off
    @State private var editingFocus: FocusEditing?

    /// Adding a focus time of your own, or changing one (by its place in `focus.windows`).
    private enum FocusEditing: Identifiable {
        case new
        case existing(Int)
        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let i): return "existing-\(i)"
            }
        }
    }

    private let coolingOffChoices = [12, 24, 48, 72]
    private let allowanceChoices = [0, 15, 30, 45, 60]

    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }

    var body: some View {
        ZStack {
            NightSky(moonInCorner: true)
            if screenTime.isAuthorized {
                steps
            } else {
                needsPermission
            }
        }
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        // Locking is a night sky, whatever the time.
        .environment(\.skyLook, .night)
        .onPanel()
        .animation(.easeInOut(duration: 0.25), value: step)
        .sheet(isPresented: $choosingAllowanceApps) { allowanceAppsSheet }
    }

    // MARK: Chrome

    private var steps: some View {
        VStack(spacing: 0) {
            topBar
            if step == .apps {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    appsPanel
                        .padding(.top, 22)
                }
                .padding(.horizontal, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        content
                            .padding(.top, 26)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                // Each step opens at its top, however far down the last one was.
                .id(step)
            }
            bottomBar
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)
        }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { s in
                    Rectangle()
                        .fill(s == step ? Theme.allowance : (s.rawValue < step.rawValue ? Theme.muted : Theme.divider))
                        .frame(width: s == step ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")

            HStack {
                if step == .mode {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(TextActionStyle(color: Theme.muted, size: 16))
                        .frame(minHeight: 44)
                } else {
                    Button { back() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 44, height: 44, alignment: .leading)
                    }
                    .accessibilityLabel("Back")
                    .foregroundStyle(Theme.muted)
                }
                Spacer()
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.title(38))
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(Theme.body)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 20)
    }

    private var title: String {
        switch step {
        case .mode: return String(localized: "How do you want to lock?")
        case .apps: return screenTime.mode == .allExcept ? String(localized: "What stays open") : String(localized: "Apps to block")
        case .websites: return String(localized: "Websites to block")
        case .focus: return String(localized: "Focus times")
        case .allowance: return String(localized: "Daily allowance")
        case .wait: return String(localized: "Emergency unlock wait")
        }
    }

    private var subtitle: String {
        switch step {
        case .mode:
            return String(localized: "Apple keeps your choices on this phone. Keyholder never sees which apps they are.")
        case .apps:
            return screenTime.mode == .allExcept
                ? String(localized: "Pick the few apps you need, like Phone, Messages, Maps and your bank. Everything else is blocked.")
                : String(localized: "Pick the apps or categories to block, such as Social and Games.")
        case .websites:
            return String(localized: "So the apps you block don't sneak back in through a browser. Works in Safari, Chrome and every other browser.")
        case .focus:
            return String(localized: "Hours when every blocked app stays shut, even with allowance or time from \(holder) left. You can change them any time in Settings.")
        case .allowance:
            return screenTime.mode == .selected
                ? String(localized: "A few minutes a day, shared by all your blocked apps. Once they're used up, the apps block until midnight.")
                : String(localized: "A few minutes a day on apps you choose. Once they're used up, those apps block until midnight.")
        case .wait:
            return String(localized: "If you ever need out without \(holder), an emergency unlock ends the block after a wait. Choose it now, while you mean it.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .mode: modeContent
        case .apps: EmptyView()
        case .websites:
            VStack(alignment: .leading, spacing: 16) {
                WebsiteWarning(holder: holder)
                WebsiteChooser(chosen: $screenTime.websites)
            }
        case .focus: focusContent
        case .allowance: allowanceContent
        case .wait: waitContent
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch step {
        case .mode:
            Button(screenTime.mode == .allExcept ? String(localized: "Choose what stays open") : String(localized: "Choose apps to block")) { next() }
                .buttonStyle(PrimaryButtonStyle())
        case .apps:
            VStack(spacing: 12) {
                Text(appsSummary)
                    .font(Theme.sans(14, .medium))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button("Next") { next() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!appsAreValid)
            }
        case .websites:
            VStack(spacing: 8) {
                Text(WebsiteText.room(screenTime.websites))
                    .font(Theme.sans(14, .medium))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button("Next") { next() }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
                if !screenTime.websites.isEmpty {
                    Button("Skip websites") {
                        screenTime.websites = []
                        next()
                    }
                    .buttonStyle(TextActionStyle(color: Theme.muted))
                    .frame(minHeight: 36)
                }
            }
        case .focus:
            VStack(spacing: 8) {
                Text(focus.isActiveSetting ? FocusText.summary(focus)
                     : String(localized: "No focus times. You can add them later in Settings."))
                    .font(Theme.sans(14, .medium))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button("Next") { next() }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
                if focus.isActiveSetting {
                    Button("Skip focus times") {
                        focus = .off
                        next()
                    }
                    .buttonStyle(TextActionStyle(color: Theme.muted))
                    .frame(minHeight: 36)
                }
            }
        case .allowance:
            Button("Next") { next() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!allowanceIsValid)
        case .wait:
            Button {
                // Without Keyholder Plus, Lock offers it first, then carries on.
                if state.canLock {
                    Task { await lockNow() }
                } else {
                    showingPaywall = true
                }
            } label: {
                Text("Lock")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(state.busy)
            .sheet(isPresented: $showingPaywall, onDismiss: {
                // Locks once the paywall is gone, so two sheets never move at once.
                if lockAfterPaywall {
                    lockAfterPaywall = false
                    Task { await lockNow() }
                }
            }) {
                PaywallSheet(onUnlocked: { lockAfterPaywall = true })
            }
        }
    }

    private func lockNow() async {
        // Focus times chosen here are saved first: they're a setting of their
        // own, and a lock that starts without them would surprise.
        if focusChanged {
            guard await state.saveFocus(focus) else { return }
        }
        await state.lock(coolingOffHours: coolingOffHours, denyAppRemoval: denyAppRemoval)
        if state.snapshot?.block?.isActive == true { dismiss() }
    }

    private func next() {
        if let n = Step(rawValue: step.rawValue + 1) { step = n }
    }

    private func back() {
        if let p = Step(rawValue: step.rawValue - 1) { step = p }
    }

    // MARK: 1. How to lock

    private var modeContent: some View {
        VStack(spacing: 12) {
            optionCard(.selected,
                       title: "Only the apps I pick",
                       detail: "Choose the apps or categories to block, such as Social and Games.",
                       badge: "Recommended")
            optionCard(.allExcept,
                       title: "Everything except essentials",
                       detail: "Every app is blocked except the few you keep open, like Phone, Messages, Maps and your bank. Apps you install later are blocked too.",
                       badge: nil)
        }
    }

    private func optionCard(_ mode: BlockMode, title: LocalizedStringKey, detail: LocalizedStringKey, badge: LocalizedStringKey?) -> some View {
        let selected = screenTime.mode == mode
        return Button {
            screenTime.mode = mode
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Rectangle()
                    .fill(selected ? Theme.allowance : Theme.divider)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 6) {
                    // Above the title, so a long title keeps to one line.
                    if let badge {
                        Text(badge)
                            .font(Theme.sans(12, .semibold))
                            .foregroundStyle(Theme.allowance)
                            .padding(.bottom, -2)
                    }
                    Text(title).font(Theme.sans(17, .semibold))
                    Text(detail)
                        .font(Theme.label)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Theme.divider : Theme.panel))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: 2. Which apps

    private var appsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if screenTime.mode == .allExcept {
                    FamilyActivityPicker(selection: $screenTime.allowedSelection)
                } else {
                    FamilyActivityPicker(selection: $screenTime.selection)
                }
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text("Apple's own picker. If a category looks empty, search for the app by name.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 4)
        }
    }

    private var appsSummary: String {
        if screenTime.mode == .allExcept {
            let n = screenTime.allowedCount
            if n == 0 { return String(localized: "Nothing kept open: every app will be blocked. Phone calls still work.") }
            return n == 1
                ? String(localized: "\(n) app stays open. Everything else is blocked.")
                : String(localized: "\(n) apps stay open. Everything else is blocked.")
        }
        let c = screenTime.selectionCounts
        return c.apps + c.categories == 0
            ? String(localized: "Pick at least one app or category.")
            : String(localized: "\(AppChange.describe(apps: c.apps, categories: c.categories)) will be blocked.")
    }

    private var appsAreValid: Bool {
        if screenTime.mode == .allExcept { return true }
        let c = screenTime.selectionCounts
        return c.apps + c.categories > 0
    }

    // MARK: 4. Focus times

    private var focusFull: Bool { focus.windows.count >= FocusSchedule.maxWindows }

    /// Focus times that aren't one of the moments, with their place in `focus.windows`.
    private var ownFocus: [(index: Int, window: FocusWindow)] {
        let moments = Set(FocusSchedule.Moment.allCases.map(\.window))
        return focus.windows.enumerated()
            .filter { !moments.contains($0.element) }
            .map { ($0.offset, $0.element) }
    }

    /// Whether Lock has focus times to save: different ones on, or turned off here.
    private var focusChanged: Bool {
        let saved = SharedStore.focusSchedule
        return focus.isActiveSetting ? focus != saved : saved.isActiveSetting
    }

    private var focusContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(String(localized: "Moments of the day"))
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            // Hours beside the names, or under all of them when one doesn't fit.
            ViewThatFits(in: .horizontal) {
                momentRows(stacked: false)
                momentRows(stacked: true)
            }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
            Text("Every day. For other hours or days, add your own below.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 10)

            VStack(spacing: 0) {
                ForEach(ownFocus, id: \.index) { item in
                    Button { editingFocus = .existing(item.index) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(FocusText.hours(item.window)).font(Theme.sans(16, .semibold))
                                Text(FocusText.days(item.window.days)).font(Theme.small).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if item.index != ownFocus.last?.index || !focusFull { RowDivider() }
                }
                if !focusFull {
                    Button { editingFocus = .new } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Add a focus time").font(Theme.sans(16, .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
            .padding(.top, 20)
            if focusFull {
                Text("You can have up to \(FocusSchedule.maxWindows) focus times.")
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 4)
                    .padding(.top, 10)
            }
        }
        .sheet(item: $editingFocus) { focusEditor($0) }
    }

    private func momentRows(stacked: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(FocusSchedule.Moment.allCases.enumerated()), id: \.element) { i, moment in
                if i > 0 { RowDivider() }
                momentRow(moment, stacked: stacked)
            }
        }
    }

    private func momentRow(_ moment: FocusSchedule.Moment, stacked: Bool) -> some View {
        let on = focus.windows.contains(moment.window)
        let unavailable = !on && focusFull
        return Button {
            if on {
                focus.windows.removeAll { $0 == moment.window }
                if focus.windows.isEmpty { focus.on = false }
            } else {
                focus.windows.append(moment.window)
                focus.on = true
            }
        } label: {
            HStack(spacing: 14) {
                Rectangle()
                    .fill(on ? Theme.allowance : Theme.divider)
                    .frame(width: 10, height: 10)
                let layout = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(FocusText.title(moment))
                        .font(Theme.sans(16, on ? .semibold : .regular))
                        .lineLimit(1)
                    if !stacked { Spacer(minLength: 0) }
                    Text(FocusText.hours(moment.window))
                        .font(Theme.sans(15, on ? .semibold : .regular))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(on ? Theme.text : Theme.muted)
                }
                if stacked { Spacer(minLength: 0) }
            }
            .padding(.vertical, stacked ? 8 : 0)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(unavailable)
        .opacity(unavailable ? 0.5 : 1)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    /// The same editor as Settings › Focus times, in a sheet of its own.
    private func focusEditor(_ editing: FocusEditing) -> some View {
        let index: Int? = {
            if case .existing(let i) = editing, focus.windows.indices.contains(i) { return i }
            return nil
        }()
        let initial = index.map { focus.windows[$0] } ?? FocusWindow(days: FocusWindow.weekdays, start: 9 * 60, end: 12 * 60)
        return NavigationStack {
            FocusWindowEditor(initial: initial, isNew: index == nil) { edited in
                if let index {
                    guard focus.windows.indices.contains(index) else { return }
                    if let edited {
                        focus.windows[index] = edited
                    } else {
                        focus.windows.remove(at: index)
                        if focus.windows.isEmpty { focus.on = false }
                    }
                } else if let edited, !focusFull {
                    focus.windows.append(edited)
                    focus.on = true
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingFocus = nil } }
            }
        }
        .nightSheet()
    }

    // MARK: 5. Daily allowance

    /// Picked apps: the allowance covers every blocked app, nothing to choose.
    /// Everything-except: Screen Time needs to be told which apps to count.
    private var allowanceNeedsApps: Bool { screenTime.mode == .allExcept }

    private var allowanceIsValid: Bool {
        screenTime.allowanceMinutes == 0 || !allowanceNeedsApps || !AppChangePlan.isEmpty(screenTime.allowanceSelection)
    }

    private var allowanceAppsSummary: String {
        let c = AppChangePlan.counts(screenTime.allowanceSelection)
        return c.apps + c.categories == 0 ? String(localized: "Choose…") : AppChange.describe(apps: c.apps, categories: c.categories)
    }

    private var allowanceContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: allowanceChoices.count), spacing: 8) {
                ForEach(allowanceChoices, id: \.self) { m in
                    ChoiceChip(label: m == 0 ? String(localized: "allowance.chip.off", defaultValue: "Off") : UnlockDuration.format(minutes: m), selected: screenTime.allowanceMinutes == m) {
                        screenTime.allowanceMinutes = m
                    }
                }
            }

            if screenTime.allowanceMinutes > 0 {
                if allowanceNeedsApps {
                    Button { choosingAllowanceApps = true } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Apps it covers").font(Theme.sans(16, .semibold))
                                Text("Opens Apple's app picker").font(Theme.small).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(allowanceAppsSummary).font(Theme.body).foregroundStyle(Theme.muted)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 18)
                        .frame(minHeight: 60)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(String(localized: "On your home screen"))
                    AllowanceBar(total: screenTime.allowanceMinutes, used: 0, available: true)
                    Text(allowanceNeedsApps
                         ? String(localized: "You can turn it off while locked, or ask \(holder) for more.")
                         : String(localized: "Spend it on any of your blocked apps. You can turn it off while locked, or ask \(holder) for more."))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .panel(padding: 18)
            } else {
                Text("No allowance: your blocked apps stay blocked all day. You can ask \(holder) for one later.")
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var allowanceAppsSheet: some View {
        NavigationStack {
            FamilyActivityPicker(
                headerText: String(localized: "Pick the apps you can use for \(UnlockDuration.format(minutes: max(screenTime.allowanceMinutes, 15))) a day in total. If a category looks empty, search for the app by name."),
                footerText: nil,
                selection: $screenTime.allowanceSelection
            )
            .navigationTitle("Allowance apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingAllowanceApps = false } }
            }
        }
        .nightSheet()
    }

    // MARK: 6. Emergency unlock wait and summary

    private var waitContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: coolingOffChoices.count), spacing: 8) {
                ForEach(coolingOffChoices, id: \.self) { hours in
                    ChoiceChip(label: hours == 12 ? String(localized: "12 h")
                                    : hours > 24 ? String(localized: "\(hours / 24) days") : String(localized: "\(hours / 24) day"),
                               selected: coolingOffHours == hours) {
                        coolingOffHours = hours
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                rule("arrow.up", "You can make it longer later, never shorter.")
                rule("bell", "\(holder) is told the moment you start one.")
                rule("arrow.uturn.backward", "Cancel before it finishes and your streak survives.")
            }

            deletionChoice

            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(String(localized: "You're locking"))
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                summaryRow("Blocking", blockingSummary)
                RowDivider()
                summaryRow("Websites", screenTime.websites.isEmpty
                           ? String(localized: "None")
                           : AppChange.websites(screenTime.websites.count))
                RowDivider()
                summaryRow("Focus times", focus.isActiveSetting ? FocusText.summary(focus) : String(localized: "Off"))
                RowDivider()
                summaryRow("Daily allowance", screenTime.allowanceMinutes > 0 && allowanceIsValid
                           ? (allowanceNeedsApps
                              ? String(localized: "\(UnlockDuration.format(minutes: screenTime.allowanceMinutes)) on \(allowanceAppsSummary)")
                              : String(localized: "\(UnlockDuration.format(minutes: screenTime.allowanceMinutes)) a day"))
                           : String(localized: "Off"))
                RowDivider()
                summaryRow("Deleting apps", denyAppRemoval ? String(localized: "Not possible") : String(localized: "Allowed"))
                RowDivider()
                summaryRow("Only unlocked by", holder)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 4)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
        }
    }

    /// Apple can stop app deletion only for every app at once, so it's a choice.
    private var deletionChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $denyAppRemoval) {
                Text("Also stop deleting apps")
                    .font(Theme.sans(16, .medium))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            Text(denyAppRemoval
                 ? String(localized: "No app on this iPhone can be deleted until you're unlocked, Keyholder included.")
                 : String(localized: "If you delete Keyholder, your lock ends and \(holder) is told."))
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
    }

    private var blockingSummary: String {
        if screenTime.mode == .allExcept {
            return AppChange.everythingExcept(screenTime.allowedCount)
        }
        let c = screenTime.selectionCounts
        return AppChange.describe(apps: c.apps, categories: c.categories)
    }

    private func rule(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.emergency)
                .frame(width: 18)
            Text(text)
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func summaryRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(Theme.label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).font(Theme.sans(14, .semibold)).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
    }

    // MARK: Pieces

    private var needsPermission: some View {
        VStack(spacing: 18) {
            PixelArt(.bear, scale: 4)
            Text("Keyholder needs Screen Time access to block apps.")
                .font(Theme.sans(17, .medium))
                .multilineTextAlignment(.center)
            Button("Allow Screen Time access") {
                Task { await screenTime.requestAuthorization() }
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("Cancel") { dismiss() }
                .buttonStyle(TextActionStyle(color: Theme.muted))
                .frame(minHeight: 44)
        }
        .padding(32)
    }
}
