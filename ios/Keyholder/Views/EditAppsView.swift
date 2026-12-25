import SwiftUI
import FamilyControls

/// Change the blocked apps while locked. Blocking more takes effect right away;
/// opening anything up is sent to the keyholder, like asking for time.
struct EditAppsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    private let mode: BlockMode
    private let current: FamilyActivitySelection
    private let start: FamilyActivitySelection
    @State private var draft: FamilyActivitySelection

    init(mode: BlockMode, current: FamilyActivitySelection, start: FamilyActivitySelection) {
        self.mode = mode
        self.current = current
        self.start = start
        _draft = State(initialValue: start)
    }

    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }
    private var plan: AppChangePlan { AppChangePlan(mode: mode, current: current, draft: draft) }
    private var pending: PendingAppChange? { state.pendingAppChange }
    private var changed: Bool { !AppChangePlan.same(draft, start) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Only when the request opens apps: websites alone show in their own sheet.
                if let request = state.snapshot?.myAppChange, let pending, !AppChangePlan.isEmpty(pending.opened) {
                    pendingBanner(request)
                }

                FamilyActivityPicker(headerText: headerText, footerText: nil, selection: $draft)

                VStack(alignment: .leading, spacing: 12) {
                    summary
                    Button {
                        Task {
                            if await state.saveAppChange(draft) { dismiss() }
                        }
                    } label: {
                        buttonLabel
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!changed || state.busy)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .background(Theme.night.ignoresSafeArea())
            .navigationTitle(mode == .allExcept ? String(localized: "What stays open") : String(localized: "Apps to block"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .nightSheet()
    }

    private var headerText: String {
        switch mode {
        case .allExcept:
            return String(localized: "Removing an app from this list blocks it right away. Keeping more apps open needs \(holder)'s OK. If a category looks empty, search for the app by name.")
        case .selected:
            // The allowance covers every blocked app, so a new one joins it.
            let blocking = SharedStore.allowanceSchedule.isOff
                ? String(localized: "Blocking more apps works right away.")
                : String(localized: "Blocking more apps works right away, and they share your daily allowance.")
            return String(localized: "\(blocking) Unblocking an app needs \(holder)'s OK. If a category looks empty, search for the app by name.")
        }
    }

    private func pendingBanner(_ request: UnlockRequest) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Theme.allowance).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("Waiting for \(holder)")
                    .font(Theme.sans(14, .semibold))
                Text("You asked to \(request.change?.request ?? String(localized: "change your apps")). It's shown below as if approved.")
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
            }
            Spacer(minLength: 0)
            Button("Withdraw") {
                Task {
                    await state.withdrawAppChange()
                    dismiss()
                }
            }
            .buttonStyle(TextActionStyle(weight: .semibold))
            .disabled(state.busy)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Theme.panel)
    }

    @ViewBuilder
    private var summary: some View {
        let plan = plan
        VStack(alignment: .leading, spacing: 6) {
            if !changed {
                Text("Tap apps above to change what's blocked.")
            } else {
                if plan.tightensAnything {
                    let c = AppChangePlan.counts(plan.closed)
                    Label("Blocked right away: \(AppChange.describe(apps: c.apps, categories: c.categories))",
                          systemImage: "lock.fill")
                }
                if plan.opensAnything {
                    let o = AppChangePlan.counts(plan.opened)
                    Label("Needs \(holder)'s OK: \(AppChange.describe(apps: o.apps, categories: o.categories))",
                          systemImage: "person.badge.key")
                } else if let pending, !AppChangePlan.isEmpty(pending.opened) {
                    Label(pending.websitesToOpen.isEmpty
                          ? String(localized: "Your request to \(holder) will be withdrawn.")
                          : String(localized: "Your request to \(holder) will be about websites only."),
                          systemImage: "arrow.uturn.backward")
                }
            }
        }
        .font(Theme.label)
        .foregroundStyle(.skyMuted)
    }

    private var buttonLabel: NameLabel {
        let plan = plan
        let save = String(localized: "Save")
        guard plan.opensAnything else { return NameLabel(save, short: save) }
        if let pending, AppChangePlan.same(pending.opened, plan.opened) { return NameLabel(save, short: save) }
        return pending == nil
            ? NameLabel(String(localized: "Save and ask \(holder)"), short: String(localized: "Save and ask"))
            : NameLabel(String(localized: "Save and ask \(holder) again"), short: String(localized: "Save and ask again"))
    }
}

/// Choose your apps before locking, from Settings: how you lock and which
/// apps. The lock steps start from these.
struct YourAppsSheet: View {
    @EnvironmentObject private var screenTime: ScreenTimeController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ChoiceChip(label: String(localized: "Everything except"), selected: screenTime.mode == .allExcept) {
                        screenTime.mode = .allExcept
                    }
                    ChoiceChip(label: String(localized: "Only apps I pick"), selected: screenTime.mode == .selected) {
                        screenTime.mode = .selected
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

                Group {
                    if screenTime.mode == .allExcept {
                        FamilyActivityPicker(
                            headerText: String(localized: "Pick the few apps that stay open, like Phone, Messages, Maps and your bank. Everything else is blocked when you lock."),
                            footerText: nil,
                            selection: $screenTime.allowedSelection)
                    } else {
                        FamilyActivityPicker(
                            headerText: String(localized: "Pick the apps or categories to block when you lock. If a category looks empty, search for the app by name."),
                            footerText: nil,
                            selection: $screenTime.selection)
                    }
                }
            }
            .background(Theme.night.ignoresSafeArea())
            .navigationTitle("Your apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        screenTime.persistSelection()
                        dismiss()
                    }
                }
            }
        }
        .nightSheet()
        .interactiveDismissDisabled()
    }
}
