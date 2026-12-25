import SwiftUI

/// Words for focus times, shared by Settings, Home and the keyholder's pages.
enum FocusText {
    /// "9:00" or "09:00", as the phone writes times.
    static func time(_ minutes: Int) -> String {
        let date = FocusSchedule.wallClock(minutes, on: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "9:00 – 12:00".
    static func hours(_ window: FocusWindow) -> String {
        "\(time(window.start)) – \(time(window.end))"
    }

    static let shortDays = [
        String(localized: "Mon"), String(localized: "Tue"), String(localized: "Wed"),
        String(localized: "Thu"), String(localized: "Fri"), String(localized: "Sat"),
        String(localized: "Sun"),
    ]

    /// "Every day", "Weekdays", "Weekends" or "Mon, Wed, Fri".
    static func days(_ days: Set<Int>) -> String {
        if days == FocusWindow.everyDay { return String(localized: "Every day") }
        if days == FocusWindow.weekdays { return String(localized: "Weekdays") }
        if days == FocusWindow.weekend { return String(localized: "Weekends") }
        return days.sorted().map { shortDays[$0] }.joined(separator: ", ")
    }

    /// "Weekdays · 9:00 – 12:00".
    static func describe(_ window: FocusWindow) -> String {
        "\(days(window.days)) · \(hours(window))"
    }

    /// For a Settings row: "Off", "Weekdays · 9:00 – 12:00", "3 focus times".
    static func summary(_ schedule: FocusSchedule) -> String {
        guard schedule.isActiveSetting else { return String(localized: "Off") }
        if schedule.windows.count == 1 { return describe(schedule.windows[0]) }
        return String(localized: "\(schedule.windows.count) focus times")
    }

    static func title(_ moment: FocusSchedule.Moment) -> String {
        switch moment {
        case .morning: return String(localized: "Morning")
        case .afternoon: return String(localized: "Afternoon")
        case .evening: return String(localized: "Evening")
        case .night: return String(localized: "Night")
        }
    }
}

/// Settings › Focus times. Moments of the day in one tap, or focus times of
/// your own with their hours and days. Free to change at any time.
struct FocusTimesSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FocusSchedule
    private let initial: FocusSchedule

    init() {
        let current = SharedStore.focusSchedule
        initial = current
        _draft = State(initialValue: current)
    }

    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }
    private var momentWindows: Set<FocusWindow> { Set(FocusSchedule.Moment.allCases.map(\.window)) }
    /// A focus time that isn't one of the moments, with where it sits in `draft.windows`.
    private struct OwnWindow: Identifiable {
        let index: Int
        let window: FocusWindow
        var id: Int { index }
    }

    private var ownWindows: [OwnWindow] {
        draft.windows.enumerated()
            .filter { !momentWindows.contains($0.element) }
            .map { OwnWindow(index: $0.offset, window: $0.element) }
    }
    private var full: Bool { draft.windows.count >= FocusSchedule.maxWindows }
    private var canSave: Bool {
        draft != initial && (!draft.on || !draft.windows.isEmpty) && draft.windows.allSatisfy(\.isValid)
    }

    var body: some View {
        NavigationStack {
            NightForm {
                Section {
                    Toggle("Focus times", isOn: $draft.on)
                    if let focus = state.currentFocus {
                        LabeledContent("Now", value: String(localized: "Until \(FocusText.time(focus.end))"))
                    }
                } footer: {
                    Text("During a focus time every blocked app stays shut, even with allowance or given time left. Time \(holder) gives you then starts when it ends.")
                }

                Section {
                    ForEach(FocusSchedule.Moment.allCases) { moment in
                        Toggle(isOn: momentBinding(moment)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(FocusText.title(moment))
                                Text(FocusText.hours(moment.window))
                                    .font(Theme.small)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .disabled(full && !draft.windows.contains(moment.window))
                    }
                } header: {
                    Text("Moments of the day")
                } footer: {
                    Text("Every day. For other hours or days, add your own below.")
                }

                Section {
                    ForEach(ownWindows) { item in
                        NavigationLink {
                            FocusWindowEditor(initial: item.window, isNew: false) { edited in
                                if let edited { draft.windows[item.index] = edited } else { draft.windows.remove(at: item.index) }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(FocusText.hours(item.window))
                                Text(FocusText.days(item.window.days))
                                    .font(Theme.small)
                                    .foregroundStyle(Theme.muted)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if !full {
                        NavigationLink {
                            FocusWindowEditor(initial: FocusWindow(days: FocusWindow.weekdays, start: 9 * 60, end: 12 * 60),
                                              isNew: true) { added in
                                if let added {
                                    draft.windows.append(added)
                                    draft.on = true
                                }
                            }
                        } label: {
                            Text("Add a focus time").foregroundStyle(Theme.accent)
                        }
                    }
                } header: {
                    Text("Your own")
                } footer: {
                    if full {
                        Text("You can have up to \(FocusSchedule.maxWindows) focus times.")
                    } else if draft.on && draft.windows.isEmpty {
                        Text("Pick a moment or add a focus time to turn focus times on.")
                    }
                }
            }
            // Short: "Plages de concentration" does not fit between Annuler and Enregistrer.
            .navigationTitle("Focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Drawn here so it's never cut between the two buttons: smaller
                // if need be, then not at all, as the page says it again below.
                ToolbarItem(placement: .principal) {
                    ViewThatFits(in: .horizontal) {
                        Text("Focus").font(Theme.sans(16, .semibold)).lineLimit(1)
                        Text("Focus").font(Theme.sans(13, .semibold)).lineLimit(1)
                        Color.clear.frame(width: 1, height: 1)
                    }
                    .foregroundStyle(Theme.text)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await state.saveFocus(draft) { dismiss() }
                        }
                    }
                    .disabled(!canSave || state.busy)
                }
            }
        }
        .nightSheet()
    }

    /// On adds the moment (and turns focus times on); off takes it away.
    private func momentBinding(_ moment: FocusSchedule.Moment) -> Binding<Bool> {
        Binding(
            get: { draft.windows.contains(moment.window) },
            set: { on in
                if on {
                    guard !draft.windows.contains(moment.window), !full else { return }
                    draft.windows.append(moment.window)
                    draft.on = true
                } else {
                    draft.windows.removeAll { $0 == moment.window }
                    if draft.windows.isEmpty { draft.on = false }
                }
            }
        )
    }
}

/// One focus time: when it starts and ends, and on which days.
struct FocusWindowEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var window: FocusWindow
    private let initial: FocusWindow
    private let isNew: Bool
    /// The edited window, or nil to delete it.
    private let onDone: (FocusWindow?) -> Void

    init(initial: FocusWindow, isNew: Bool, onDone: @escaping (FocusWindow?) -> Void) {
        self.initial = initial
        self.isNew = isNew
        self.onDone = onDone
        _window = State(initialValue: initial)
    }

    var body: some View {
        NightForm {
            Section {
                DatePicker("Starts", selection: timeBinding(\.start), displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: timeBinding(\.end), displayedComponents: .hourAndMinute)
            } footer: {
                if window.length < FocusSchedule.minimumMinutes {
                    Text("A focus time lasts at least 15 minutes.")
                        .foregroundStyle(Theme.danger)
                } else if window.crossesMidnight {
                    Text("Ends the next day, at \(FocusText.time(window.end)).")
                }
            }

            Section {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { day in
                        let on = window.days.contains(day)
                        Button {
                            if on { window.days.remove(day) } else { window.days.insert(day) }
                        } label: {
                            Text(FocusText.shortDays[day])
                                .font(Theme.sans(13, on ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .foregroundStyle(on ? Theme.night : Theme.text)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(on ? Theme.accent : Theme.night))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(FocusText.shortDays[day])
                        .accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }
                .padding(.vertical, 4)
                HStack(spacing: 8) {
                    ChoiceChip(label: String(localized: "Every day"), selected: window.days == FocusWindow.everyDay) {
                        window.days = FocusWindow.everyDay
                    }
                    ChoiceChip(label: String(localized: "Weekdays"), selected: window.days == FocusWindow.weekdays) {
                        window.days = FocusWindow.weekdays
                    }
                    ChoiceChip(label: String(localized: "Weekends"), selected: window.days == FocusWindow.weekend) {
                        window.days = FocusWindow.weekend
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Days")
            } footer: {
                if window.days.isEmpty {
                    Text("Pick at least one day.")
                        .foregroundStyle(Theme.danger)
                }
            }

            if !isNew {
                Section {
                    Button("Delete focus time", role: .destructive) {
                        onDone(nil)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? String(localized: "New focus time") : String(localized: "Focus time"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? String(localized: "Add") : String(localized: "Done")) {
                    onDone(window)
                    dismiss()
                }
                .disabled(!window.isValid || (!isNew && window == initial))
            }
        }
    }

    /// A time of day as the picker's date, stored as minutes after midnight.
    private func timeBinding(_ keyPath: WritableKeyPath<FocusWindow, Int>) -> Binding<Date> {
        Binding(
            get: { FocusSchedule.wallClock(window[keyPath: keyPath], on: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                window[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
