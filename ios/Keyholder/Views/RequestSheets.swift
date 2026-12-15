import SwiftUI

/// Locked person asks for time. The keyholder decides the real duration.
struct RequestUnlockSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let holder = state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder")
        NavigationStack {
            NightForm {
                Section {
                    ForEach(UnlockDuration.presets) { duration in
                        Button {
                            Task {
                                await state.requestUnlock(duration)
                                dismiss()
                            }
                        } label: {
                            HStack {
                                Text(duration.label)
                                Spacer()
                                // A set length says it all; "Rest of today" says how long that is.
                                if case .restOfDay = duration {
                                    Text(UnlockDuration.format(minutes: duration.minutes(now: state.serverNow)))
                                        .foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .disabled(state.busy)
                    }
                    CustomDurationPicker(
                        actionTitle: { String(localized: "Ask for \(UnlockDuration.format(minutes: $0))") },
                        disabled: state.busy
                    ) { minutes in
                        Task {
                            await state.requestUnlock(.custom(minutes))
                            dismiss()
                        }
                    }
                } header: {
                    Text("How long?")
                } footer: {
                    Text(state.snapshot?.block?.isAllExcept == true
                         ? String(localized: "\(holder) decides how much. Your apps open as soon as they give it; lock again to save the rest until midnight.")
                         : String(localized: "\(holder) decides how much. Your apps open as soon as they give it. It only counts while you use them, and ends at midnight."))
                }
            }
            .navigationTitle("Ask \(holder)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .nightSheet()
    }
}

/// Keyholder answers a request, or gives time unprompted.
struct DecideRequestSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEnd = false

    let held: HeldKey

    private var request: UnlockRequest? { held.pendingRequest }
    /// When their focus time ends, while they're in one: time given starts then.
    private var focusUntil: Date? {
        guard let until = held.focusUntil, until > state.serverNow else { return nil }
        return until
    }

    var body: some View {
        NavigationStack {
            NightForm {
                Section {
                    if let request {
                        Text(request.requestedMinutes.map { String(localized: "\(held.profile.displayName) is asking for \(UnlockDuration.format(minutes: $0)).") }
                             ?? String(localized: "\(held.profile.displayName) is asking for time."))
                    } else {
                        Text("\(held.profile.displayName) has not asked. You can still give time.")
                    }
                    Text("\(held.requestsThisWeek) requests this week.")
                        .foregroundStyle(Theme.muted)
                    if let focusUntil {
                        Text("\(held.profile.displayName) is in a focus time until \(focusUntil.shortTime).")
                            .foregroundStyle(Theme.muted)
                    }
                    if let endsAt = held.block?.breakGlassEndsAt {
                        Label {
                            Countdown(until: endsAt, offset: state.clockOffset,
                                      prefix: held.block?.endsForPlus == true ? String(localized: "Lock ends in ") : String(localized: "Emergency unlock in "))
                        } icon: {
                            PixelArt(.emergency, scale: 2)
                        }
                    }
                }

                Section {
                    ForEach(UnlockDuration.presets) { duration in
                        Button(duration.label) {
                            Task {
                                await act(.approvedTimed, duration: duration)
                                dismiss()
                            }
                        }
                        .disabled(state.busy)
                    }
                    CustomDurationPicker(
                        actionTitle: { String(localized: "Give \(UnlockDuration.format(minutes: $0))") },
                        disabled: state.busy
                    ) { minutes in
                        Task {
                            await act(.approvedTimed, duration: .custom(minutes))
                            dismiss()
                        }
                    }
                } header: {
                    Text("Give time")
                } footer: {
                    if let focusUntil {
                        Text("Their apps open at \(focusUntil.shortTime), when their focus time ends.")
                    } else {
                        Text(held.block?.isAllExcept == true
                             ? String(localized: "Their apps open right away. They can lock again to save the rest until midnight.")
                             : String(localized: "Their apps open right away. It only counts down while they're using them, and ends at midnight."))
                    }
                }

                Section {
                    Button("End their block", role: .destructive) { confirmEnd = true }
                        .disabled(state.busy)
                    if request != nil {
                        Button("Say no") {
                            Task {
                                await act(.denied)
                                dismiss()
                            }
                        }
                        .disabled(state.busy)
                    }
                } footer: {
                    Text("Ending the block resets their streak. Their record is kept.")
                }
            }
            .navigationTitle(held.profile.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .confirmationDialog("End \(held.profile.displayName)'s block?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End block", role: .destructive) {
                    Task {
                        await act(.approvedEnd)
                        dismiss()
                    }
                }
            }
        }
        .nightSheet()
    }

    private func act(_ decision: RequestDecision, duration: UnlockDuration? = nil) async {
        if let request {
            await state.decide(request, decision: decision, duration: duration)
        } else {
            await state.holderUnlock(held, decision: decision, duration: duration)
        }
    }
}

/// "Custom…" row that expands into hour and minute wheels, from 15 minutes to 24 hours.
struct CustomDurationPicker: View {
    let actionTitle: (Int) -> String
    var disabled = false
    let action: (Int) -> Void

    @State private var expanded: Bool

    init(actionTitle: @escaping (Int) -> String, disabled: Bool = false, startExpanded: Bool = false,
         action: @escaping (Int) -> Void) {
        self.actionTitle = actionTitle
        self.disabled = disabled
        self.action = action
        _expanded = State(initialValue: startExpanded)
    }
    @State private var hours = 0
    @State private var minutes = 45

    private let minuteSteps = Array(stride(from: 0, through: 55, by: 5))

    private var total: Int { hours * 60 + minutes }
    private var isValid: Bool {
        total >= UnlockDuration.minimumMinutes && total <= UnlockDuration.maximumMinutes
    }

    var body: some View {
        if expanded {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    Picker("Hours", selection: $hours) {
                        ForEach(0..<25, id: \.self) { Text("\($0) h").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .frame(maxWidth: .infinity, maxHeight: 130)
                    .clipped()

                    Picker("Minutes", selection: $minutes) {
                        ForEach(minuteSteps, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .frame(maxWidth: .infinity, maxHeight: 130)
                    .clipped()
                }
                .labelsHidden()

                Button(isValid ? actionTitle(total)
                       : (total < UnlockDuration.minimumMinutes ? String(localized: "At least 15 minutes") : String(localized: "At most 24 hours"))) {
                    action(total)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!isValid || disabled)
            }
            .padding(.vertical, 4)
        } else {
            Button {
                withAnimation { expanded = true }
            } label: {
                HStack {
                    Text("Custom…")
                    Spacer()
                    Image(systemName: "chevron.down").foregroundStyle(Theme.muted)
                }
            }
            .disabled(disabled)
        }
    }
}
