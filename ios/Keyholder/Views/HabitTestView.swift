import FamilyControls
import ManagedSettings
import StoreKit
import SwiftUI

// A TEST, not a feature: can Screen Time tell Keyholder, in the background,
// which apps are becoming a habit? Shown in TestFlight builds only (Settings,
// last row), in English only, and not translated on purpose. It counts apart
// from the lock (`HabitWatch`) and never blocks anything.
// To be removed (or turned into the real feature) once the answer is known.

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

struct HabitTestView: View {
    @EnvironmentObject private var screenTime: ScreenTimeController

    @State private var settings = HabitWatch.Settings()
    @State private var apps: [ApplicationToken] = []
    /// Today first.
    @State private var days: [HabitDay] = []
    @State private var told: [HabitWatch.Told] = []
    /// The day shown, counted back from today.
    @State private var back = 0
    @State private var choosing = false
    @State private var picked = FamilyActivitySelection(includeEntireCategory: true)
    @State private var starting = false
    @State private var failure: String?
    @State private var deleting = false

    var body: some View {
        NightPage {
            TitleText("Habit *test*")
                .padding(.top, 8)
            Text(verbatim: "Counts how long each app is open and tells you when one is becoming a habit. It only counts: your lock and allowance work as before, and the numbers stay on this iPhone.")
                .font(Theme.body)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .followsSky()
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 24) {
                control
                if settings.startedAt != nil {
                    habits
                    usage
                    erase
                }
            }
            .padding(.top, 24)
            .padding(.bottom, NightSky.groundHeight)
        }
        .task {
            // The numbers arrive while the page is open: read again now and then.
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
        .sheet(isPresented: $choosing) { picker }
    }

    // MARK: On and off

    private var control: some View {
        PanelSection("The count", footer: status) {
            if screenTime.isAuthorized {
                Toggle(isOn: Binding(get: { settings.on }, set: { turn($0) })) {
                    Text(verbatim: "Count my app use").font(Theme.sans(16))
                }
                .tint(Theme.accent)
                .frame(minHeight: 50)
                .disabled(starting)
                RowDivider()
                Button { choose() } label: {
                    HStack {
                        Text(verbatim: "Apps to count").font(Theme.sans(16)).foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                        Text(verbatim: settings.watched.isEmpty ? "Choose…" : "\(settings.watched.count)")
                            .font(Theme.body)
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(starting)
                RowDivider()
                Toggle(isOn: Binding(get: { settings.quick }, set: { HabitWatch.setQuick($0); reload() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Quick try").font(Theme.sans(16))
                        Text(verbatim: "Get a message as soon as an app passes its next mark today, 5 minutes for one you haven't opened yet.")
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.accent)
                .padding(.vertical, 12)
            } else {
                Button { Task { await screenTime.requestAuthorization() } } label: {
                    Text(verbatim: "Allow Screen Time access")
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                .buttonStyle(TextActionStyle(color: Theme.accent, size: 16, weight: .regular))
            }
        }
    }

    private var status: String {
        if starting { return "Starting. This can take a moment." }
        if let failure { return "iOS refused: \(failure)" }
        guard settings.on, let since = settings.startedAt else {
            return "Off. Nothing is counted."
        }
        return "Counting \(settings.watched.count) apps since \(since.formatted(date: .abbreviated, time: .shortened)), with \(settings.events) alerts set."
    }

    private func turn(_ on: Bool) {
        failure = nil
        guard on else {
            HabitWatch.stop()
            return reload()
        }
        guard let selection = HabitWatch.selection, !selection.applicationTokens.isEmpty else { return choose() }
        start(selection)
    }

    private func choose() {
        picked = HabitWatch.selection ?? FamilyActivitySelection(includeEntireCategory: true)
        choosing = true
    }

    /// Hundreds of alerts take iOS a moment, so not on the main thread.
    private func start(_ selection: FamilyActivitySelection) {
        starting = true
        failure = nil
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
            reload()
        }
    }

    private func reload() {
        settings = HabitWatch.settings
        apps = HabitWatch.apps
        days = HabitWatch.days()
        told = HabitWatch.told
    }

    private var picker: some View {
        NavigationStack {
            FamilyActivityPicker(
                headerText: "Tick every category, so every app is counted. If a category looks empty, search for the app by name.",
                footerText: nil,
                selection: $picked)
                .background(Theme.night.ignoresSafeArea())
                .navigationTitle(Text(verbatim: "Apps to count"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { choosing = false } label: { Text(verbatim: "Cancel") }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            choosing = false
                            start(picked)
                        } label: { Text(verbatim: "Start counting") }
                        .disabled(picked.applicationTokens.isEmpty)
                    }
                }
        }
        .nightSheet()
        .interactiveDismissDisabled()
    }

    // MARK: What it found

    private var habits: some View {
        let forming = HabitRules.forming(days).sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        let tries = told.filter { !$0.habit && $0.day == HabitWatch.dayName(Date()) }
        return PanelSection("Becoming a habit", footer: "The rule: \(HabitRules.habitMinutes) minutes or more on \(HabitRules.habitDays) of the last \(HabitRules.window) days.") {
            if forming.isEmpty && tries.isEmpty {
                note("Nothing yet")
            }
            ForEach(Array(forming.enumerated()), id: \.element.key) { index, item in
                if index > 0 { RowDivider() }
                row(item.key, "\(item.value) of \(HabitRules.window) days")
            }
            ForEach(Array(tries.enumerated()), id: \.element.app) { index, item in
                if index > 0 || !forming.isEmpty { RowDivider() }
                row(item.app, "Quick try")
            }
        }
    }

    private var usage: some View {
        let day = days.indices.contains(back) ? days[back] : HabitDay()
        let used = day.apps.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        return PanelSection("Time spent", footer: "To compare: iPhone Settings › Screen Time › See All App & Website Activity. Apps under \(settings.marks.first ?? HabitRules.habitMinutes) minutes aren't listed."
                            + (day.ignored > 0 ? " Left out as impossible: \(day.ignored) \(day.ignored == 1 ? "alert" : "alerts")." : "")) {
            HStack {
                step("chevron.left", "Day before", enabled: back < HabitRules.window - 1) { back += 1 }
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
            ForEach(used, id: \.key) { app, minutes in
                RowDivider()
                row(app, HabitRules.range(minutes, marks: settings.marks))
            }
        }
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

    private var erase: some View {
        PanelSection(footer: "Stops counting and forgets the apps and every number.") {
            Button { deleting = true } label: {
                Text(verbatim: "Delete the test data")
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            }
            .buttonStyle(TextActionStyle(color: Theme.danger, size: 16, weight: .regular))
            .confirmationDialog(Text(verbatim: "Delete the test data?"), isPresented: $deleting, titleVisibility: .visible) {
                Button(role: .destructive) {
                    HabitWatch.deleteEverything()
                    back = 0
                    reload()
                } label: { Text(verbatim: "Delete") }
            }
        }
    }

    // MARK: Rows

    /// iOS draws the app's icon and name: Keyholder never learns either.
    private func row(_ app: Int, _ value: String) -> some View {
        HStack(spacing: 12) {
            if apps.indices.contains(app) {
                Label(apps[app])
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(Theme.body)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .frame(minHeight: 50)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(Theme.sans(16))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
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
