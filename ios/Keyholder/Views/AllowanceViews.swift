import SwiftUI
import FamilyControls

/// "Today's allowance · 20 of 30 min left" over six square blocks. The yellow
/// blocks are what's left, so they empty as the minutes are used.
struct AllowanceBar: View {
    let total: Int
    let used: Int
    let available: Bool
    var title = String(localized: "Today's allowance")
    /// The phone's date or time looks set by hand: the apps stay shut until it's right.
    var clockMoved = false
    /// Inside a button that opens the Daily allowance page.
    var opens = false

    private var left: Int { available ? max(0, total - min(used, total)) : 0 }
    private var leftText: String {
        if total < 60 { return String(localized: "\(left) of \(total) min left") }
        return String(localized: "\(UnlockDuration.format(minutes: left)) of \(UnlockDuration.format(minutes: total)) left")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.label).foregroundStyle(.skyMuted)
                Spacer()
                Text(available ? leftText : clockMoved ? String(localized: "Paused") : String(localized: "Used up"))
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(available ? SkyInkStyle(tone: .text) : SkyInkStyle(tone: .allowance))
                    .monospacedDigit()
                if opens {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.skyMuted)
                }
            }
            AllowanceBlocks(fraction: total > 0 ? Double(left) / Double(total) : 0)
            if !available {
                Text(clockMoved
                     ? String(localized: "Your iPhone's date or time was changed. Turn on Set Automatically in Settings › General › Date & Time to use your allowance.")
                     : String(localized: "Those apps open again at midnight."))
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(available ? String(localized: "Daily allowance: \(leftText)")
                            : clockMoved ? String(localized: "Daily allowance paused: the date or time was changed")
                            : String(localized: "Daily allowance used up until midnight"))
    }
}

/// Six square-cornered blocks, filled from the left up to `fraction` of the
/// whole. The block where it stops is filled in part, so the bar drains a
/// minute at a time rather than a block at a time.
struct AllowanceBlocks: View {
    let fraction: Double
    var color = Theme.allowance
    var count = 6

    /// Any time left shows, if only as a sliver.
    private var shown: Double { fraction > 0 ? min(1, max(fraction, 0.02)) : 0 }
    /// Gold and slate in a panel; on the sky, what reads against it.
    @Environment(\.skyInk) private var ink

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in
                let part = min(1, max(0, shown * Double(count) - Double(i)))
                Rectangle()
                    .fill(ink.allowanceEmpty.color)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Rectangle()
                                .fill(color == Theme.allowance ? ink.allowanceFull.color
                                      : color == Theme.given ? ink.success : color)
                                .frame(width: proxy.size.width * part)
                        }
                    }
                    .frame(height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Time the keyholder gave, once today's allowance is used up or when there
/// is none: the same blocks in mint, filled to what was given and draining
/// as it's used. Its whole is what was given, however it compares with the
/// allowance: 2 hours given after a 30-minute allowance fills the bar too.
struct GivenTimeBar: View {
    /// Seconds still to use.
    let left: Int
    /// Seconds given since the balance last started from nothing.
    let total: Int
    let holder: String

    private var leftMinutes: Int { left / 60 }
    private var totalMinutes: Int { max(leftMinutes, total / 60) }
    private var leftText: String {
        if totalMinutes < 60 { return String(localized: "\(leftMinutes) of \(totalMinutes) min left") }
        return String(localized: "\(UnlockDuration.format(minutes: leftMinutes)) of \(UnlockDuration.format(minutes: totalMinutes)) left")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Given time from \(holder)").font(Theme.label).foregroundStyle(.skyMuted)
                Spacer()
                Text(leftText)
                    .font(Theme.sans(14, .semibold))
                    .foregroundStyle(.skyText)
                    .monospacedDigit()
            }
            AllowanceBlocks(fraction: total > 0 ? Double(left) / Double(total) : 0, color: Theme.given)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Given time from \(holder): \(leftText)"))
    }
}

/// The locked person's allowance: what they have, changing it (less alone,
/// more by asking), and turning it off. On picked apps it covers every blocked app;
/// on everything-except, the apps chosen for it here.
struct AllowanceSheet: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var tour: TourController
    @Environment(\.dismiss) private var dismiss
    @State private var confirmOff = false
    @State private var changing = false

    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }

    var body: some View {
        let minutes = SharedStore.allowanceMinutes
        let schedule = SharedStore.allowanceSchedule
        // Picked apps: the allowance is shared by all of them, nothing to choose.
        let coversBlocked = SharedStore.blockMode == .selected
        let selection = MonitorScheduler.allowanceApps()
        let hasApps = !AppChangePlan.isEmpty(selection)
        let pending = state.snapshot?.myAllowanceRequest

        NavigationStack {
            NightForm {
                Section {
                    if schedule.isOff {
                        Text("You have no daily allowance. Everything in your block stays blocked all day.")
                            .foregroundStyle(.skyMuted)
                    } else {
                        if schedule.isUniform {
                            LabeledContent("Each day", value: UnlockDuration.format(minutes: minutes))
                        } else {
                            LabeledContent("Today", value: minutes > 0 ? UnlockDuration.format(minutes: minutes) : String(localized: "None"))
                            LabeledContent("The week") {
                                Text(schedule.summary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        if hasApps, minutes > 0 {
                            LabeledContent("Left today", value: SharedStore.allowanceAvailableToday
                                           ? String(localized: "About \(UnlockDuration.format(minutes: max(0, minutes - SharedStore.allowanceUsedToday)))")
                                           : String(localized: "Used up until midnight"))
                        }
                    }
                } footer: {
                    if coversBlocked, !schedule.isOff {
                        Text("Shared by all your blocked apps: spend it on whichever you like. Apps you block later share it too.")
                    }
                }

                if !schedule.isOff, !coversBlocked {
                    Section {
                        NavigationLink {
                            AllowanceAppsPicker(initial: selection, minutes: max(minutes, schedule.biggest))
                        } label: {
                            LabeledContent("Apps it covers", value: hasApps ? appsSummary(selection) : String(localized: "Choose…"))
                        }
                    } footer: {
                        Text(hasApps
                             ? String(localized: "Everything is blocked, so the allowance is for the apps you pick here. Changing them keeps the time you've already used today.")
                             : String(localized: "\(holder) gave you this allowance. Choose which apps it covers to start using it."))
                    }
                }

                Section {
                    if let pending {
                        Text("You asked for \(pending.schedule.summary.lowercasedFirst). Waiting for \(holder)…")
                        Button("Withdraw request") { Task { await state.withdrawAllowanceRequest() } }
                            .disabled(state.busy)
                    } else {
                        Button { changing = true } label: {
                            if schedule.isOff {
                                NameLabel(String(localized: "Ask \(holder) for an allowance"), short: String(localized: "Ask for an allowance"))
                            } else {
                                Text("Change your allowance")
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle(inForm: true))
                        .disabled(state.busy)
                        .tourAnchor(.allowancePlan)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                } footer: {
                    if pending != nil {
                        Text("Nothing changes until \(holder) approves. Withdraw it to choose another amount.")
                    } else if schedule.isOff {
                        Text("\(holder) decides how much. Turning it down is always up to you.")
                    } else {
                        Text("Less starts right away. More is a request to \(holder), who decides.")
                    }
                }

                if !schedule.isOff {
                    Section {
                        Button("Turn off allowance", role: .destructive) { confirmOff = true }
                            .foregroundStyle(Theme.danger)
                            .disabled(state.busy)
                    } footer: {
                        Text(coversBlocked
                             ? String(localized: "Your blocked apps block right away. Only \(holder) can turn it back on.")
                             : String(localized: "Those apps block right away. Only \(holder) can turn it back on."))
                    }
                }
            }
            .navigationDestination(isPresented: $changing) {
                AllowanceScheduleEditor(
                    initial: schedule,
                    title: String(localized: "Your allowance"),
                    footer: footer(schedule),
                    lessFooter: schedule.isUniform
                        ? String(localized: "You have \(UnlockDuration.format(minutes: schedule.biggest)) now. Less starts right away.")
                        : String(localized: "Less starts right away."),
                    button: { button(for: $0, now: schedule) },
                    warning: { $0.isAtMost(schedule) ? nil
                        : String(localized: "This is more than you have now, so it's a request to \(holder). Nothing changes until they approve.") }
                ) { new in
                    Task { await state.changeAllowance(to: new) }
                }
            }
            .navigationTitle("Daily allowance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Turn off your daily allowance?", isPresented: $confirmOff, titleVisibility: .visible) {
                Button("Turn off", role: .destructive) { Task { await state.turnOffAllowance() } }
            } message: {
                Text(coversBlocked
                     ? String(localized: "Your blocked apps block right away. Only \(holder) can turn it back on.")
                     : String(localized: "Those apps block right away. Only \(holder) can turn it back on."))
            }
        }
        // The tour opens this page for "Change your allowance" and closes it itself.
        .overlay { TourOverlay(onAllowancePage: true) }
        .interactiveDismissDisabled(tour.current?.opensAllowance == true)
        .nightSheet()
    }

    /// Under the amounts, until one is chosen.
    private func footer(_ schedule: AllowanceSchedule) -> String {
        if schedule.isOff { return String(localized: "\(holder) decides how much. Turning it down is always up to you.") }
        guard schedule.isUniform else { return String(localized: "Less starts right away. More is a request to \(holder), who decides.") }
        return String(localized: "You have \(UnlockDuration.format(minutes: schedule.biggest)) now. Less starts right away. More is a request to \(holder), who decides.")
    }

    /// "Save" for less, "Ask Sam for 1 h a day" for more.
    private func button(for new: AllowanceSchedule, now: AllowanceSchedule) -> NameLabel {
        guard !new.isAtMost(now) else { return NameLabel(String(localized: "Save"), short: String(localized: "Save")) }
        guard new.isUniform else { return NameLabel(String(localized: "Ask \(holder)"), short: String(localized: "Ask")) }
        let amount = UnlockDuration.format(minutes: new.biggest)
        return NameLabel(String(localized: "Ask \(holder) for \(amount) a day"), short: String(localized: "Ask for \(amount) a day"))
    }

    private func appsSummary(_ s: FamilyActivitySelection) -> String {
        let c = AppChangePlan.counts(s)
        return AppChange.describe(apps: c.apps, categories: c.categories)
    }
}

/// Apple's picker for the apps the allowance covers, with an explicit Save.
/// Only for everything-except blocks; on picked apps it covers them all.
struct AllowanceAppsPicker: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FamilyActivitySelection
    let minutes: Int

    init(initial: FamilyActivitySelection, minutes: Int) {
        _draft = State(initialValue: initial)
        self.minutes = minutes
    }

    var body: some View {
        FamilyActivityPicker(
            headerText: String(localized: "Pick the apps you can use for \(UnlockDuration.format(minutes: minutes)) a day in total. If a category looks empty, search for the app by name."),
            footerText: nil,
            selection: $draft
        )
        .navigationTitle("Allowance apps")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    state.setAllowanceApps(draft)
                    dismiss()
                }
                .disabled(AppChangePlan.isEmpty(draft))
            }
        }
    }
}

/// Sets the allowance for the week: the same every day, one amount for
/// weekdays and one for the weekend, or each day by itself. Used by the
/// keyholder (who can set anything, with Save at the top) and the locked person
/// (whose increases become a request: said in red under the amounts as soon as
/// one is chosen, and on the button under them).
/// Pushed inside a NavigationStack.
struct AllowanceScheduleEditor: View {
    enum Shape: String, CaseIterable, Identifiable {
        // Short, so each fits on one line of its segment.
        case everyDay = "Every day"
        case weekdaysAndWeekend = "Weekends"
        case eachDay = "Each day"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .everyDay: return String(localized: "Every day")
            case .weekdaysAndWeekend: return String(localized: "Weekends")
            // Its own key: in French the segment reads "day by day", unlike the "Each day" row.
            case .eachDay: return String(localized: "allowance.shape.eachDay", defaultValue: "Each day")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var shape: Shape
    @State private var days: [Int]

    private let initial: AllowanceSchedule
    private let title: String
    private let footer: String
    /// In place of the footer once a smaller week is chosen.
    private let lessFooter: String?
    /// What the button under the amounts says. Without it, Save is at the top.
    private let button: ((AllowanceSchedule) -> NameLabel)?
    /// A sentence shown in red, in place of the footer, for a week that won't simply be saved.
    private let warning: (AllowanceSchedule) -> String?
    private let onSave: (AllowanceSchedule) -> Void

    private static let dayNames = [
        String(localized: "Monday"), String(localized: "Tuesday"), String(localized: "Wednesday"),
        String(localized: "Thursday"), String(localized: "Friday"), String(localized: "Saturday"),
        String(localized: "Sunday"),
    ]
    private static let steps = [0, 15, 30, 45, 60, 90, 120, 180, 240]

    init(initial: AllowanceSchedule, title: String = String(localized: "Daily allowance"), footer: String, lessFooter: String? = nil,
         button: ((AllowanceSchedule) -> NameLabel)? = nil,
         warning: @escaping (AllowanceSchedule) -> String? = { _ in nil },
         onSave: @escaping (AllowanceSchedule) -> Void) {
        self.initial = initial
        self.title = title
        self.footer = footer
        self.lessFooter = lessFooter
        self.button = button
        self.warning = warning
        self.onSave = onSave
        _days = State(initialValue: initial.days)
        _shape = State(initialValue: initial.isUniform ? .everyDay
                       : (initial.isWeekdaysAndWeekend ? .weekdaysAndWeekend : .eachDay))
    }

    /// What Save sends: the days as the chosen shape shows them.
    private var schedule: AllowanceSchedule {
        switch shape {
        case .everyDay: return AllowanceSchedule(minutes: days[0])
        case .weekdaysAndWeekend: return AllowanceSchedule(weekdays: days[0], weekend: days[5])
        case .eachDay: return AllowanceSchedule(minutes: 0, days: days)
        }
    }

    /// The usual steps, plus whatever amounts are set now.
    private var choices: [Int] {
        Array(Set(Self.steps + initial.days)).sorted()
    }

    var body: some View {
        NightForm {
            Section {
                Picker("Allowance", selection: $shape) {
                    ForEach(Shape.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                switch shape {
                case .everyDay:
                    row(String(localized: "Each day"), [0, 1, 2, 3, 4, 5, 6])
                case .weekdaysAndWeekend:
                    row(String(localized: "Monday to Friday"), [0, 1, 2, 3, 4])
                    row(String(localized: "Saturday and Sunday"), [5, 6])
                case .eachDay:
                    ForEach(0..<7, id: \.self) { i in row(Self.dayNames[i], [i]) }
                }
            } footer: {
                if let asking = warning(schedule) {
                    Text(asking)
                        .font(Theme.sans(14, .semibold))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let lessFooter, schedule != initial {
                    Text(lessFooter)
                } else {
                    Text(footer)
                }
            }
            if let button {
                Section {
                    Button { save() } label: { button(schedule) }
                        .buttonStyle(PrimaryButtonStyle(inForm: true))
                        .disabled(schedule == initial)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if button == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(schedule == initial)
                }
            }
        }
    }

    private func save() {
        onSave(schedule)
        dismiss()
    }

    /// One amount for the days at `indexes`.
    private func row(_ label: String, _ indexes: [Int]) -> some View {
        Picker(label, selection: Binding(
            get: { days[indexes[0]] },
            set: { value in for i in indexes { days[i] = value } }
        )) {
            ForEach(choices, id: \.self) { m in
                Text(m == 0 ? String(localized: "None") : UnlockDuration.format(minutes: m)).tag(m)
            }
        }
        .pickerStyle(.menu)
    }
}

extension String {
    /// "30 min a day" stays; "Off" and "Up to…" read right mid-sentence.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
