import SwiftUI

/// The one paywall. It appears where a person starts or tightens their own
/// lock without a plan, and from Settings. Keyholders never reach it.
///
/// Rules it keeps (PLAN.md section 10): every price, period and trial length
/// comes from the store; annual is emphasized, monthly is secondary, lifetime
/// is a quiet line; terms, Restore, Terms and Privacy are always on screen;
/// no countdowns, no urgency, and closing it is always one tap.
struct PaywallView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var entitlements: EntitlementManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let source: PaywallSource
    /// Runs after a purchase or restore the server has confirmed.
    var onPurchased: () -> Void = {}

    @State private var selected: PaywallPlan.Kind = .annual

    private var plan: PaywallPlan? {
        entitlements.plans.first { $0.kind == selected } ?? entitlements.plans.first
    }
    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? "your keyholder" }
    private var isLocked: Bool { state.snapshot?.block?.isActive == true }
    private var lapsed: Bool { state.snapshot?.entitlement?.hasLapsed == true }

    var body: some View {
        ZStack {
            BlurredLandscape()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button("Not now") { close() }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.white60)
                            .disabled(entitlements.working)
                    }
                    .padding(.top, 18)

                    Text(title)
                        .font(Theme.headline(34))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 22)
                    Text(subtitle)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.white60)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)

                    plansSection
                        .padding(.top, 26)

                    if let message = entitlements.message {
                        Text(message)
                            .font(Theme.helper)
                            .foregroundStyle(Theme.white60)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 16)
                    }

                    footer
                        .padding(.top, 22)
                        .padding(.bottom, 28)
                }
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(entitlements.working)
        .task {
            entitlements.message = nil
            await SupabaseService.shared.logEvent("paywall_viewed", props: ["source": source.rawValue])
            await entitlements.loadPlans()
            if !entitlements.plans.contains(where: { $0.kind == selected }), let first = entitlements.plans.first {
                selected = first.kind
            }
        }
    }

    // MARK: Words

    private var title: String {
        if lapsed { return "Your plan has ended." }
        switch source {
        case .lock: return "Lock your own apps."
        case .apps, .allowance: return "A plan is needed to block more."
        case .settings, .home: return Billing.planName
        }
    }

    private var subtitle: String {
        if lapsed && isLocked {
            return "Your lock stays on until \(holder) lifts it. To block more, or to start a new lock later, pick a plan. Holding a key is always free."
        }
        if lapsed {
            return "To lock your own apps again, pick a plan. Holding a key is always free."
        }
        switch source {
        case .lock:
            return "\(holder) holds your key. A plan covers locking your own apps. Holding a friend's key is always free."
        case .apps, .allowance:
            return "Your lock stays as it is. Holding a key is always free."
        case .settings, .home:
            return "For locking your own apps, with a friend holding the key. Holding a key is always free."
        }
    }

    // MARK: Plans

    @ViewBuilder
    private var plansSection: some View {
        if entitlements.plans.isEmpty {
            if entitlements.loadingPlans {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
            } else if entitlements.storeAvailable {
                Button("Try again") { Task { await entitlements.loadPlans() } }
                    .buttonStyle(GlassPillStyle(fullWidth: true))
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(entitlements.plans.filter { $0.kind != .lifetime }) { option in
                    planCard(option)
                }
                if let lifetime = entitlements.plans.first(where: { $0.kind == .lifetime }) {
                    lifetimeRow(lifetime)
                }

                if let plan {
                    Button {
                        Task {
                            if await entitlements.purchase(plan) { finish() }
                        }
                    } label: {
                        if entitlements.working {
                            ProgressView().tint(Theme.ink)
                        } else {
                            Text(buttonTitle(plan))
                        }
                    }
                    .buttonStyle(LockFlowButtonStyle())
                    .disabled(entitlements.working)
                    .padding(.top, 10)

                    // Price, period, trial and renewal, for the plan that is selected.
                    Text(plan.terms)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.white60)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func buttonTitle(_ plan: PaywallPlan) -> String {
        if let trial = plan.trial { return "Start \(trial) free" }
        return plan.kind == .lifetime ? "Buy once" : "Subscribe"
    }

    private func planCard(_ option: PaywallPlan) -> some View {
        let isSelected = option.kind == selected
        let emphasized = option.kind == .annual
        return Button {
            selected = option.kind
        } label: {
            HStack(alignment: .center, spacing: 14) {
                radio(isSelected)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(option.kind == .annual ? "Yearly" : "Monthly")
                            .font(.system(size: emphasized ? 19 : 17, weight: .semibold))
                        if emphasized {
                            TrackedLabel(text: option.savePercent.map { "BEST VALUE · SAVE \($0)%" } ?? "BEST VALUE",
                                         color: Theme.orangeLight)
                        }
                    }
                    Text(option.trial.map { "\($0) free, then \(option.priceLine)" } ?? option.priceLine)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.white60)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, emphasized ? 20 : 15)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(cornerRadius: 20)
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(isSelected ? Theme.orangeLight : .clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func lifetimeRow(_ option: PaywallPlan) -> some View {
        let isSelected = option.kind == selected
        return Button {
            selected = option.kind
        } label: {
            HStack(spacing: 14) {
                radio(isSelected)
                Text("Or pay once: \(option.price) for lifetime")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? .white : Theme.white60)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 18)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func radio(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? Theme.orangeLight : Theme.white40, lineWidth: 1.5).frame(width: 20, height: 20)
            if on { Circle().fill(Theme.orangeLight).frame(width: 10, height: 10) }
        }
    }

    // MARK: Restore, Terms, Privacy

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Restore Purchases") {
                Task {
                    if await entitlements.restore() { finish() }
                }
            }
            .disabled(entitlements.working)
            if let terms = Billing.termsURL {
                Text("·")
                Button("Terms") { openURL(terms) }
            }
            if let privacy = Billing.privacyURL {
                Text("·")
                Button("Privacy") { openURL(privacy) }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.white60)
        .frame(maxWidth: .infinity)
    }

    private func finish() {
        close()
        onPurchased()
    }

    private func close() {
        if state.paywall == source { state.paywall = nil }
        dismiss()
    }
}

// MARK: - Presenting it

private struct PaywallPresenter: ViewModifier {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var entitlements: EntitlementManager
    let source: PaywallSource
    let onPurchased: () -> Void

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { state.paywall == source ? source : nil },
            set: { if $0 == nil, state.paywall == source { state.paywall = nil } }
        )) { source in
            PaywallView(source: source, onPurchased: onPurchased)
                .environmentObject(state)
                .environmentObject(entitlements)
        }
    }
}

extension View {
    /// Shows the paywall over this screen when `AppState.paywall` asks for this
    /// source. Each screen that can need a plan presents its own, because only
    /// the frontmost sheet can present another.
    func paywall(_ source: PaywallSource, onPurchased: @escaping () -> Void = {}) -> some View {
        modifier(PaywallPresenter(source: source, onPurchased: onPurchased))
    }
}
