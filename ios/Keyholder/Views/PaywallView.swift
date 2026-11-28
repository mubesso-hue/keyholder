import SwiftUI
import StoreKit

/// The subscription offer: a free week, then monthly or yearly. Shown right
/// after signing up (with "Not now") and when someone without a subscription
/// taps "Lock my apps". Holding a key never leads here.
struct PaywallContent: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var subscriptions: SubscriptionStore
    /// Called once the person has a subscription.
    let onSubscribed: () -> Void
    /// "Not now" / "Close".
    let onSkip: () -> Void
    var skipLabel = "Not now"

    @State private var selectedID: String?
    @State private var notice: String?

    private var selected: Product? {
        subscriptions.products.first { $0.id == selectedID } ?? subscriptions.yearly ?? subscriptions.products.first
    }
    private var trial: String? { subscriptions.eligibleForTrial ? selected?.freeTrialLength : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PixelArt(.bear, scale: 4)
                .padding(.bottom, 12)
            TitleText(trial != nil ? "Your first week\nis *free*" : "Lock your *apps*", size: 44)
            Text("A subscription is only for locking your own apps. Holding someone's key stays free.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Group {
                if subscriptions.products.isEmpty {
                    unavailable
                } else {
                    plans
                }
            }
            .padding(.top, 20)

            VStack(alignment: .leading, spacing: 8) {
                point("Cancel any time in your Apple account. You keep what you paid for until it ends.")
                point("If it ends while you're locked, your block carries on. You just can't start a new one.")
            }
            .padding(.top, 16)

            if subscriptions.ownedByAnotherAccount {
                note("This Apple ID already has a Keyholder subscription, tied to another Keyholder account. Sign in with that account to use it.",
                     color: Theme.allowance)
                    .padding(.top, 14)
            }
            if let notice {
                note(notice, color: Theme.allowance).padding(.top, 14)
            }

            Spacer(minLength: 20)

            Button {
                Task { await buy() }
            } label: {
                if subscriptions.working {
                    ProgressView().tint(Theme.night)
                } else {
                    Text(trial != nil ? "Start free week" : "Subscribe")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selected == nil || subscriptions.working)

            // What will be charged, in full, right under the button.
            if let selected {
                Text(billingLine(selected))
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }

            HStack(spacing: 14) {
                Button("Restore purchases") { Task { await restore() } }
                Rectangle().fill(Theme.muted).frame(width: 4, height: 4).accessibilityHidden(true)
                Button(skipLabel) { onSkip() }
            }
            .buttonStyle(TextActionStyle(color: Theme.text, size: 14, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(subscriptions.working)
            .padding(.top, 4)

            LegalLinks(prefix: nil)
                .frame(maxWidth: .infinity)
        }
        .task {
            await subscriptions.loadProducts()
            if selectedID == nil { selectedID = subscriptions.yearly?.id ?? subscriptions.products.first?.id }
        }
        .onChange(of: state.needsSubscription) { _, needs in
            // Bought on another device, restored, or picked up from the App Store.
            if !needs { onSubscribed() }
        }
    }

    // MARK: Plans

    private var plans: some View {
        VStack(spacing: 10) {
            ForEach(subscriptions.products, id: \.id) { product in
                let isSelected = product.id == selected?.id
                Button {
                    selectedID = product.id
                } label: {
                    HStack(alignment: .center, spacing: 14) {
                        Rectangle()
                            .fill(isSelected ? Theme.allowance : Theme.divider)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(product.id.hasSuffix("yearly") ? "Yearly" : "Monthly")
                                .font(Theme.sans(17, .semibold))
                            Text(detail(product))
                                .font(Theme.label)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Text(product.displayPrice)
                            .font(Theme.sans(17, .semibold))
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

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            if subscriptions.loadFailed {
                Text("The App Store isn't answering. Check your connection and try again.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { Task { await subscriptions.loadProducts() } }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.muted)
                    Text("Loading prices…").foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: 16, padding: 16)
    }

    /// "€10.00 a year · €0.83 a month" for yearly, "€1.00 a month" for monthly.
    private func detail(_ product: Product) -> String {
        guard product.subscription?.subscriptionPeriod.unit == .year else { return product.pricePerPeriod }
        let perMonth = (product.price / 12).formatted(product.priceFormatStyle)
        return "\(product.pricePerPeriod) · \(perMonth) a month"
    }

    private func billingLine(_ product: Product) -> String {
        if let trial {
            return "\(trial) free, then \(product.pricePerPeriod). Renews automatically until you cancel."
        }
        return "\(product.pricePerPeriod). Renews automatically until you cancel."
    }

    // MARK: Actions

    private func buy() async {
        guard let selected else { return }
        notice = nil
        switch await subscriptions.purchase(selected) {
        case .purchased:
            await state.refresh()
            if !state.needsSubscription { onSubscribed() }
        case .cancelled:
            break
        case .pending:
            notice = "Waiting for approval. Locking opens as soon as the purchase goes through."
        case .failed(let message):
            notice = message
        }
    }

    private func restore() async {
        notice = nil
        let found = await subscriptions.restore()
        await state.refresh()
        if !state.needsSubscription {
            onSubscribed()
        } else if !found && !subscriptions.ownedByAnotherAccount {
            notice = "No subscription found for this Apple ID."
        }
    }

    // MARK: Pieces

    private func point(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Rectangle().fill(Theme.muted).frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Theme.label)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The offer as a full page, right after signing up.
struct SignUpOfferView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                PaywallContent(onSubscribed: { state.showSignUpOffer = false },
                               onSkip: { state.showSignUpOffer = false })
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                    .padding(.bottom, NightSky.groundHeight + 16)
                    .frame(minHeight: geo.size.height, alignment: .top)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(NightSky())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }
}

/// The offer as a sheet, from "Lock my apps" and from Settings.
struct PaywallSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    /// Carry on into the lock flow once subscribed.
    var thenLock = true

    var body: some View {
        NavigationStack {
            ScrollView {
                PaywallContent(onSubscribed: {
                    if thenLock && !state.lockedByAnotherAccount && state.snapshot?.keyholder != nil && state.snapshot?.block?.isActive != true {
                        state.sheet = .lock
                    } else {
                        dismiss()
                    }
                }, onSkip: { dismiss() }, skipLabel: "Not now")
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

/// "Terms · Privacy", linking to the site once it is set.
struct LegalLinks: View {
    /// Words before the links, such as "By continuing you agree to the".
    let prefix: String?

    var body: some View {
        if let terms = SharedConfig.siteURL("terms"), let privacy = SharedConfig.siteURL("privacy") {
            VStack(spacing: 2) {
                if let prefix {
                    Text(prefix).font(Theme.small).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 10) {
                    Link("Terms of Use", destination: terms)
                    Rectangle().fill(Theme.muted).frame(width: 3, height: 3).accessibilityHidden(true)
                    Link("Privacy Policy", destination: privacy)
                }
                .font(Theme.sans(13, .medium))
                .tint(Theme.accent)
                .frame(minHeight: 32)
            }
        }
    }
}
