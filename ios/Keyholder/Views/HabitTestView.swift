import FamilyControls
import ManagedSettings
import StoreKit
import SwiftUI

// A TEST, not a feature: can Keyholder notice, in the background, that an app
// is becoming a habit, and say so without crying wolf? Shown in TestFlight
// builds only (Settings, last row), in English only, and not translated on
// purpose. It counts apart from the lock (`HabitWatch`) and never blocks
// anything. To be removed, or turned into the real feature, once it's known.

enum BuildChannel {
    /// True in TestFlight builds, and in Debug builds outside the store
    /// screenshots. False in App Store builds.
    static func showsTests() async -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("-StoreShot") || arguments.contains("-ShowTests")
        #else
        guard let result = try? await AppTransaction.shared else { return false }
        switch result {
        case .verified(let transaction), .unverified(let transaction, _):
            return transaction.environment == .sandbox
        }
        #endif
    }
}

// MARK: - Your habits

struct HabitTestView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController

    @State private var settings = HabitWatch.Settings()
    @State private var apps: [ApplicationToken] = []
    @State private var verdicts: [HabitVerdict] = []
    @State private var answers = HabitWatch.Answers()
    /// Full days counted in the last week.
    @State private var fullDays = 0
    @State private var choosing = false
    @State private var starting = false
    @State private var failure: String?
    @State private var example: String?
    @State private var deleting = false

    var body: some View {
        NightPage {
            TitleText("Your *habits*")
                .padding(.top, 8)
            if settings.startedAt == nil {
                Text(verbatim: "A test, in this TestFlight build only. Keyholder notices when an app is turning into a habit and asks if you want less of it. It only counts: your lock and allowance work as before, and the numbers stay on this iPhone.")
                    .font(Theme.body)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .followsSky()
                    .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 24) {
                if settings.startedAt != nil {
                    worthALook
                    usedALot
                    useful
                }
                count
                if settings.startedAt != nil { erase }
            }
            .padding(.top, 20)
            .padding(.bottom, NightSky.groundHeight)
        }
        .task {
            HabitWatch.noteLock(state.snapshot?.block?.startedAt)
            // The numbers arrive while the page is open: read again now and then.
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .sheet(isPresented: $choosing) {
            HabitPicker { selection in start(selection) }
        }
    }

    private func reload() async {
        // Three weeks of files: read away from the main thread.
        let read = await Task.detached { () -> (HabitWatch.Settings, [ApplicationToken], [HabitVerdict], HabitWatch.Answers, Int) in
            let week = HabitWatch.fullDays().prefix(HabitRules.window)
            return (HabitWatch.settings, HabitWatch.apps, HabitWatch.verdicts(), HabitWatch.answers, week.filter(\.counted).count)
        }.value
        (settings, apps, verdicts, answers, fullDays) = read
    }

    // MARK: What it found

    private var worthALook: some View {
        let habits = verdicts.filter { $0.isHabit && !answers.isUseful($0.app) }
            .sorted { ($1.signs.count, $1.regularDays) < ($0.signs.count, $0.regularDays) }
        return PanelSection("Worth a look", footer: habits.isEmpty ? waiting : nil) {
            if habits.isEmpty {
                Text(verbatim: "Nothing yet")
                    .font(Theme.sans(16))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            ForEach(Array(habits.enumerated()), id: \.element.app) { index, verdict in
                if index > 0 { RowDivider() }
                Button { state.path.append(.habitAsk(verdict.app)) } label: {
                    HabitRow(token: token(verdict.app), detail: HabitWords.list(verdict.signs)) {
                        if answers.last(verdict.app) == .less { HabitValue("You said yes") }
                        HabitChevron()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var waiting: String {
        let rule = "It takes regular use (\(HabitRules.habitMinutes) minutes or more on \(HabitRules.habitDays) of the last \(HabitRules.window) days) and at least two warning signs."
        guard fullDays < HabitRules.habitDays else { return rule }
        return rule + " Full days counted so far: \(fullDays)."
    }

    @ViewBuilder private var usedALot: some View {
        let quiet = verdicts.filter { $0.isRegular && !$0.isHabit && !answers.isUseful($0.app) }
            .sorted { ($1.regularDays, $0.app) < ($0.regularDays, $1.app) }
        if !quiet.isEmpty {
            PanelSection("Used a lot, no message", footer: "Regular use with fewer than two signs. Keyholder stays quiet.") {
                ForEach(Array(quiet.enumerated()), id: \.element.app) { index, verdict in
                    if index > 0 { RowDivider() }
                    HabitRow(token: token(verdict.app),
                             detail: verdict.signs.first.map { "One sign: \(HabitWords.name($0).lowercased())" } ?? "No warning sign") {
                        HabitValue("\(verdict.regularDays) of \(HabitRules.window) days")
                    }
                }
            }
        }
    }

    @ViewBuilder private var useful: some View {
        let useful = answers.useful
        if !useful.isEmpty {
            PanelSection("Useful", footer: "You said these are useful, so Keyholder leaves them alone.") {
                ForEach(Array(useful.enumerated()), id: \.element) { index, app in
                    if index > 0 { RowDivider() }
                    HabitRow(token: token(app), detail: "Never mentioned") {
                        Button {
                            HabitWatch.answer(.undo, app)
                            Task { await reload() }
                        } label: { Text(verbatim: "Undo").frame(minHeight: 44) }
                            .buttonStyle(TextActionStyle(color: Theme.accent, size: 15))
                    }
                }
            }
        }
    }

    private func token(_ app: Int) -> ApplicationToken? { apps.indices.contains(app) ? apps[app] : nil }

    // MARK: The count

    private var count: some View {
        PanelSection("The count", footer: status) {
            if screenTime.isAuthorized || HabitWatch.isSample {
                Toggle(isOn: Binding(get: { settings.on }, set: { turn($0) })) {
                    Text(verbatim: "Count my app use").font(Theme.sans(16))
                }
                .tint(Theme.accent)
                .frame(minHeight: 54)
                .disabled(starting)
                RowDivider()
                link("Apps to count", value: settings.watched.isEmpty ? "Choose…" : "\(settings.watched.count)") { choosing = true }
                    .disabled(starting)
                if settings.startedAt != nil {
                    RowDivider()
                    link("Time spent") { state.path.append(.habitTime) }
                    RowDivider()
                    link("Send me an example message") { sendExample() }
                }
            } else {
                Button { Task { await screenTime.requestAuthorization() } } label: {
                    Text(verbatim: "Allow Screen Time access")
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                .buttonStyle(TextActionStyle(color: Theme.accent, size: 16, weight: .regular))
            }
        }
    }

    private func link(_ title: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(Theme.sans(16)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if let value { HabitValue(value) }
                HabitChevron()
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var status: String {
        if starting { return "Starting. This can take a moment." }
        if let failure { return "iOS refused: \(failure)" }
        if let example { return example }
        guard settings.on, let since = settings.startedAt else {
            return "Off. Nothing is counted."
        }
        let counting = "Counting \(settings.watched.count) apps, \(settings.close.count) of them every minute (last set \(since.formatted(date: .abbreviated, time: .shortened)), \(settings.events) signals)."
        guard let refused = settings.nightFailure else { return counting }
        return counting + " iOS refused to count the nights: \(refused)"
    }

    private func turn(_ on: Bool) {
        failure = nil
        example = nil
        guard on else {
            HabitWatch.stop()
            Task { await reload() }
            return
        }
        guard let selection = HabitWatch.selection, !selection.applicationTokens.isEmpty else { return choosing = true }
        start(selection)
    }

    /// Hundreds of signals take iOS a moment, so not on the main thread.
    private func start(_ selection: FamilyActivitySelection) {
        starting = true
        failure = nil
        example = nil
        Task {
            await PushRegistrar.requestPermissionAndRegister()
            failure = await Task.detached { () -> String? in
                do {
                    try HabitWatch.start(selection)
                    return nil
                } catch {
                    return "\(error)"
                }
            }.value
            starting = false
            await reload()
        }
    }

    private func sendExample() {
        Task {
            await PushRegistrar.requestPermissionAndRegister()
            let sent = await Task.detached { HabitWatch.sendExample() }.value
            example = sent ? "On its way: a message in a few seconds. Tap it."
                : "No example yet: no app has been counted long enough today."
        }
    }

    private var erase: some View {
        PanelSection(footer: "Stops counting and forgets the apps, your answers and every number.") {
            Button { deleting = true } label: {
                Text(verbatim: "Delete the test data")
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            .buttonStyle(TextActionStyle(color: Theme.danger, size: 16, weight: .regular))
            .confirmationDialog(Text(verbatim: "Delete the test data?"), isPresented: $deleting, titleVisibility: .visible) {
                Button(role: .destructive) {
                    HabitWatch.deleteEverything()
                    example = nil
                    Task { await reload() }
                } label: { Text(verbatim: "Delete") }
            }
        }
    }
}

// MARK: - Apps to count

/// Apple's picker, with what Keyholder recommends above it. Keyholder can't
/// tick categories itself, or see which category an app is in.
private struct HabitPicker: View {
    let onStart: (FamilyActivitySelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked = HabitWatch.selection ?? FamilyActivitySelection(includeEntireCategory: true)
    /// While searching, the list needs the room.
    @State private var typing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !typing { recommendations }
                FamilyActivityPicker(selection: $picked)
            }
            .background(Theme.night.ignoresSafeArea())
            .navigationTitle(Text(verbatim: "Apps to count"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text(verbatim: "Cancel") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                        onStart(picked)
                    } label: { Text(verbatim: "Start counting") }
                        .disabled(picked.applicationTokens.isEmpty)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .nightSheet()
        .interactiveDismissDisabled()
    }

    private var recommendations: some View {
        VStack(alignment: .leading, spacing: 10) {
            advice(1, "We recommend", "Social, Games, Entertainment",
                   "Studies link these most often to phone use that gets out of hand.")
            advice(0.5, "Worth adding", "Information & Reading, Shopping & Food",
                   "Easy to get lost in too, but less studied.")
            advice(0, "Better left out", "Productivity & Finance, Travel, Utilities",
                   "You usually open these to get something done.")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The list below keeps enough room at any text size.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func advice(_ gold: CGFloat, _ title: String, _ categories: String, _ why: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            HabitSquare(gold: gold).padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(Theme.sans(13, .medium)).foregroundStyle(Theme.muted)
                Text(verbatim: categories).font(Theme.sans(15, .semibold)).foregroundStyle(Theme.text)
                Text(verbatim: why).font(Theme.sans(13)).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Want less of this?

/// One app, and why Keyholder asks. Opened by the message and by "Worth a look".
struct HabitAskView: View {
    let app: Int
    @EnvironmentObject private var state: AppState
    @State private var verdict: HabitVerdict?
    @State private var token: ApplicationToken?

    var body: some View {
        NightPage {
            TitleText("Want *less* of this?")
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 20) {
                PanelSection(nil) {
                    HabitRow(token: token, detail: "\(HabitRules.habitMinutes) min or more on \(shown.regularDays) of the last \(HabitRules.window) days") {}
                        .frame(minHeight: 72)
                }
                PanelSection("Why Keyholder asks", footer: "Counted on this iPhone. Nobody else sees it, not even your keyholder.") {
                    ForEach(HabitSign.allCases, id: \.self) { sign in
                        if sign != HabitSign.allCases.first { RowDivider() }
                        row(sign)
                    }
                }
            }
            .padding(.top, 18)

            Spacer(minLength: 24)

            VStack(spacing: 10) {
                Button { answer(.less) } label: { Text(verbatim: "Yes, add it to my lock") }
                    .buttonStyle(PrimaryButtonStyle())
                    .followsSky()
                Button { answer(.useful) } label: { Text(verbatim: "No, this one’s useful") }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: true, onSky: true))
                Button { answer(.later) } label: { Text(verbatim: "Not now").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(TextActionStyle(color: Theme.muted, size: 15))
                    .followsSky()
                Text(verbatim: "This is a test: Yes only writes your answer down. Nothing is blocked.")
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .followsSky()
            }
            .padding(.bottom, NightSky.groundHeight)
        }
        .task {
            let app = app
            (verdict, token) = await Task.detached { () -> (HabitVerdict, ApplicationToken?) in
                let apps = HabitWatch.apps
                return (HabitRules.judge(app, HabitWatch.fullDays(), lockedDaysAgo: HabitWatch.lockedDaysAgo()),
                        apps.indices.contains(app) ? apps[app] : nil)
            }.value
        }
    }

    private var shown: HabitVerdict { verdict ?? HabitVerdict(app: app) }

    private func row(_ sign: HabitSign) -> some View {
        let found = shown.signs.contains(sign)
        return HStack(alignment: .top, spacing: 14) {
            HabitSquare(gold: found ? 1 : 0).padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: HabitWords.name(sign))
                    .font(Theme.sans(16))
                    .foregroundStyle(found ? Theme.text : Theme.muted)
                Text(verbatim: HabitWords.reason(sign, shown))
                    .font(Theme.sans(14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: found ? "Yes" : "No"))
    }

    private func answer(_ answer: HabitWatch.Answer) {
        HabitWatch.answer(answer, app)
        if state.path.last == .habitAsk(app) { state.path.removeLast() }
    }
}

// MARK: - Time spent

/// The minutes behind it, to compare with Screen Time in iPhone Settings.
struct HabitTimeView: View {
    @State private var apps: [ApplicationToken] = []
    /// Today first.
    @State private var days: [HabitDay] = []
    /// The day shown, counted back from today.
    @State private var back = 0

    var body: some View {
        let day = days.indices.contains(back) ? days[back] : HabitDay()
        let used = Set(day.apps.keys).union(day.late)
            .sorted { (day.apps[$1] ?? 0, $0) < (day.apps[$0] ?? 0, $1) }
        return NightPage {
            TitleText("Time *spent*")
                .padding(.top, 8)
            PanelSection(nil, footer: footer(day)) {
                HStack {
                    step("chevron.left", "Day before", enabled: back < HabitRules.window) { back += 1 }
                    Spacer()
                    Text(verbatim: dayTitle).font(Theme.sans(16, .semibold))
                    Spacer()
                    step("chevron.right", "Day after", enabled: back > 0) { back -= 1 }
                }
                .frame(minHeight: 50)
                RowDivider()
                HStack {
                    Text(verbatim: "Whole phone").font(Theme.sans(16, .semibold))
                    Spacer(minLength: 8)
                    Text(verbatim: HabitRules.range(day.phone, marks: HabitRules.phoneMarks))
                        .font(Theme.sans(15, .semibold))
                }
                .frame(minHeight: 50)
                ForEach(used, id: \.self) { app in
                    RowDivider()
                    HabitRow(token: apps.indices.contains(app) ? apps[app] : nil, detail: detail(app, day)) {
                        HabitValue(HabitRules.range(day.apps[app] ?? 0, marks: day.plan.marks(app)))
                    }
                }
            }
            .padding(.top, 18)
            .padding(.bottom, NightSky.groundHeight)
        }
        .task {
            while !Task.isCancelled {
                (apps, days) = await Task.detached { (HabitWatch.apps, HabitWatch.days(Date(), HabitRules.window + 1)) }.value
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    private func detail(_ app: Int, _ day: HabitDay) -> String? {
        var parts: [String] = []
        if day.plan.close.contains(app) {
            let returns = day.returns[app] ?? 0
            parts.append(returns == 1 ? "at least 1 return" : "at least \(returns) returns")
        }
        if day.late.contains(app) { parts.append("late at night") }
        guard !parts.isEmpty else { return nil }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    private func footer(_ day: HabitDay) -> String {
        var text = "To compare: iPhone Settings › Screen Time › See All App & Website Activity. A return means the app was closed for more than \(Int(HabitRules.away / 60)) minutes, then opened again; quick peeks can be missed. Only the apps counted every minute show returns."
        if day.ignored > 0 { text += " Left out as impossible: \(day.ignored) \(day.ignored == 1 ? "signal" : "signals")." }
        return text
    }

    private var dayTitle: String {
        switch back {
        case 0: return "Today"
        case 1: return "Yesterday"
        default:
            let date = Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()
            return date.formatted(.dateTime.weekday(.wide).day().month())
        }
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? Theme.accent : Theme.disabled)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: label))
    }
}

// MARK: - Shared pieces

private enum HabitWords {
    static func name(_ sign: HabitSign) -> String {
        switch sign {
        case .returns: return "Keeps coming back"
        case .late: return "Late at night"
        case .climbing: return "Climbing"
        case .afterLock: return "Rising after a lock"
        }
    }

    /// "Keeps coming back, late at night, climbing".
    static func list(_ signs: [HabitSign]) -> String {
        let line = signs.map { name($0).lowercased() }.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    static func reason(_ sign: HabitSign, _ verdict: HabitVerdict) -> String {
        switch sign {
        case .returns:
            guard let returns = verdict.returns else {
                return "Needs \(HabitRules.returnDays) days of counting every minute"
            }
            if returns == 0 { return "No returns on a normal day" }
            return "At least \(returns) \(returns == 1 ? "return" : "returns") on a normal day"
        case .late:
            return "After \(HabitRules.lateFrom):00 on \(verdict.lateNights) of \(HabitRules.window) nights"
        case .climbing:
            guard let change = verdict.change else { return "Needs two weeks of counting" }
            return days(change, "last week", "this week")
        case .afterLock:
            switch verdict.lock {
            case .none: return "No lock started in the last two weeks"
            case .tooEarly: return "Needs \(HabitRules.normalDays) days before the lock and \(HabitRules.normalDays) after"
            case .since(let change): return days(change, "before the lock", "since the lock")
            }
        }
    }

    private static func days(_ change: HabitVerdict.Change, _ before: String, _ after: String) -> String {
        "Normal day \(before): \(HabitRules.range(change.before, marks: change.steps))\nNormal day \(after): \(HabitRules.range(change.after, marks: change.steps))"
    }
}

/// A small square: gold, half gold, or dim.
private struct HabitSquare: View {
    let gold: CGFloat

    var body: some View {
        Rectangle()
            .fill(Theme.divider)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.allowance).frame(width: 12 * gold) }
            .frame(width: 12, height: 12)
            .accessibilityHidden(true)
    }
}

/// An app, a line about it, and something at the end. iOS draws the icon and
/// the name: Keyholder never learns either.
private struct HabitRow<Trailing: View>: View {
    let token: ApplicationToken?
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let token {
                Label(token)
                    .labelStyle(.iconOnly)
                    .frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let token {
                    Label(token)
                        .labelStyle(.titleOnly)
                        .lineLimit(1)
                } else {
                    Text(verbatim: "An app").font(Theme.sans(16))
                }
                if let detail {
                    Text(verbatim: detail)
                        .font(Theme.sans(13.5))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 9)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

private struct HabitValue: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(Theme.sans(14))
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
            .layoutPriority(1)
    }
}

private struct HabitChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.muted)
            .accessibilityHidden(true)
    }
}
