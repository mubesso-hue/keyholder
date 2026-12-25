import SwiftUI

/// Keyholder Plus: the plans in RevenueCat's current offering, priced by the
/// App Store. Shown only at the end of the lock flow, when someone without it
/// taps Lock. Holding a key never leads here.
struct PaywallContent: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var plus: PlusStore
    /// Called once the server says this account may lock.
    let onUnlocked: () -> Void
    let onClose: () -> Void

    @State private var selectedID: String?
    @State private var notice: String?
    @State private var finished = false

    private var selected: PlusStore.Plan? {
        plus.plans.first { $0.id == selectedID } ?? plus.plans.first
    }
    private var trial: String? { selected?.trial }

    private var title: String {
        guard let trial else { return String(localized: "Keyholder *Plus*") }
        return trial == String(localized: "1 week")
            ? String(localized: "Your first week\nis *free*")
            : String(localized: "Try it free\nfor *\(trial)*")
    }

    private var buyLabel: String {
        guard let selected else { return String(localized: "Continue") }
        if !selected.isSubscription { return String(localized: "Buy once") }
        if let trial {
            return trial == String(localized: "1 week") ? String(localized: "Start free week") : String(localized: "Start free trial")
        }
        return String(localized: "Subscribe")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PixelArt(.bear, scale: 4)
                .padding(.bottom, 12)
            TitleText(title, size: 44)
            Text("Locking your own phone needs Keyholder Plus. Holding someone's key stays free.")
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Group {
                if !plus.isAvailable {
                    unavailable("Purchases aren't available in this version of Keyholder.", retry: false)
                } else if plus.plans.isEmpty {
                    if plus.loadFailed {
                        unavailable("The App Store isn't answering. Check your connection and try again.", retry: true)
                    } else {
                        loadingPrices
                    }
                } else {
                    plans
                }
            }
            .padding(.top, 20)

            VStack(alignment: .leading, spacing: 8) {
                point("Subscriptions renew until you cancel. Cancel any time in your Apple account; you keep what you paid for until it ends.")
                point("If it ends while you're locked, your lock ends too, once the emergency unlock wait you chose is over.")
            }
            .padding(.top, 16)

            if let notice {
                Text(notice)
                    .font(Theme.label)
                    .foregroundStyle(Theme.allowance)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }

            Spacer(minLength: 20)

            Button {
                Task { await buy() }
            } label: {
                if plus.working {
                    ProgressView().tint(Theme.night)
                } else {
                    Text(buyLabel)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selected == nil || plus.working)

            // What will be charged, in full, right under the button.
            if let selected {
                Text(selected.terms)
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }

            HStack(spacing: 14) {
                Button("Restore purchases") { Task { await restore() } }
                    .disabled(!plus.isAvailable)
                Rectangle().fill(Theme.muted).frame(width: 4, height: 4).accessibilityHidden(true)
                Button("Not now") { onClose() }
            }
            .buttonStyle(TextActionStyle(color: Theme.text, size: 14, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(plus.working)
            .padding(.top, 4)

            LegalLinks(prefix: nil)
                .frame(maxWidth: .infinity)
        }
        .task {
            await plus.loadPlans()
            if selectedID == nil { selectedID = plus.plans.first?.id }
        }
        .onChange(of: state.canLock) { _, can in
            // Bought on another device, or picked up from RevenueCat meanwhile.
            if can { finish() }
        }
    }

    // MARK: Plans

    private func planTitle(of plan: PlusStore.Plan) -> some View {
        Text(plan.title)
            .font(Theme.sans(17, .semibold))
            .lineLimit(1)
    }

    @ViewBuilder
    private func planBadge(of plan: PlusStore.Plan) -> some View {
        if let badge = plan.badge {
            Text(badge)
                .font(Theme.sans(12, .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.night)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.success))
        }
    }

    private var plans: some View {
        VStack(spacing: 10) {
            ForEach(plus.plans) { plan in
                let isSelected = plan.id == selected?.id
                Button {
                    selectedID = plan.id
                } label: {
                    HStack(alignment: .center, spacing: 14) {
                        Rectangle()
                            .fill(isSelected ? Theme.allowance : Theme.divider)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            // The saving goes underneath rather than cut the name.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 6) {
                                    planTitle(of: plan)
                                    planBadge(of: plan)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    planTitle(of: plan)
                                    planBadge(of: plan)
                                }
                            }
                            Text(plan.detail)
                                .font(Theme.label)
                                .foregroundStyle(.skyMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            if let trial = plan.trial {
                                // On one line where it can be, a touch smaller if need be.
                                ViewThatFits(in: .horizontal) {
                                    Text("\(trial) free").font(Theme.label).lineLimit(1)
                                    Text("\(trial) free").font(Theme.small).lineLimit(1)
                                    Text("\(trial) free").font(Theme.label)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .foregroundStyle(Theme.allowance)
                            }
                        }
                        Spacer(minLength: 8)
                        // The amount billed is the biggest price on the row (Apple's rule).
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(plan.price)
                                .font(Theme.sans(17, .semibold))
                            Text(plan.unit)
                                .font(Theme.small)
                                .foregroundStyle(Theme.muted)
                        }
                        .fixedSize()
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isSelected ? Theme.divider : Theme.panel))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }

    private var loadingPrices: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Theme.muted)
            Text("Loading prices…").foregroundStyle(.skyMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 16, padding: 16)
    }

    private func unavailable(_ text: LocalizedStringKey, retry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
            if retry {
                Button("Try again") { Task { await plus.loadPlans() } }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 16, padding: 16)
    }

    // MARK: Actions

    private func buy() async {
        guard let selected else { return }
        notice = nil
        switch await plus.purchase(selected) {
        case .purchased:
            if await state.confirmPlus() {
                finish()
            } else {
                notice = String(localized: "Your purchase went through. Locking opens as soon as Keyholder hears from the App Store, usually within a minute. You can also tap Restore purchases.")
            }
        case .cancelled:
            break
        case .pending:
            notice = String(localized: "Waiting for approval. Locking opens as soon as the purchase goes through.")
        case .failed(let message):
            notice = message
        }
    }

    private func restore() async {
        notice = nil
        switch await plus.restore() {
        case .some(true):
            if await state.confirmPlus() {
                finish()
            } else {
                notice = String(localized: "Found it. Locking opens as soon as Keyholder catches up, usually within a minute.")
            }
        case .some(false):
            notice = String(localized: "No Keyholder Plus purchase found for this Apple ID.")
        case .none:
            notice = String(localized: "The App Store isn't answering. Check your connection and try again.")
        }
    }

    /// Once: a purchase and the snapshot it brings can both report it.
    private func finish() {
        guard !finished else { return }
        finished = true
        onUnlocked()
    }

    // MARK: Pieces

    private func point(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Rectangle().fill(Theme.muted).frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.label)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The paywall as a sheet over the lock flow.
struct PaywallSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Called once this account may lock; the sheet closes itself.
    let onUnlocked: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                PaywallContent(onUnlocked: {
                    onUnlocked()
                    dismiss()
                }, onClose: { dismiss() })
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(Theme.night.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .nightSheet()
    }
}

/// "Terms of Use · Privacy Policy". Always shown: the App Store wants both
/// next to anything for sale.
struct LegalLinks: View {
    /// Words before the links, such as "By continuing you agree to the".
    let prefix: String?

    var body: some View {
        VStack(spacing: 2) {
            if let prefix {
                Text(prefix).font(Theme.small).foregroundStyle(.skyMuted)
            }
            HStack(spacing: 10) {
                Link("Terms of Use", destination: SharedConfig.termsURL)
                Rectangle().fill(Theme.muted).frame(width: 3, height: 3).accessibilityHidden(true)
                Link("Privacy Policy", destination: SharedConfig.privacyURL)
            }
            .font(Theme.sans(13, .medium))
            .tint(Theme.accent)
            .frame(minHeight: 32)
        }
    }
}
