import Foundation
import SwiftUI
import RevenueCat

/// Names and links for the plan. Nothing here is a price or a product id:
/// those come from the store through the current RevenueCat offering.
enum Billing {
    /// The RevenueCat entitlement every product unlocks.
    static let entitlementID = "plus"
    static let planName = "Keyholder+"
    /// Set in Config.xcconfig. Terms defaults to Apple's standard licence agreement.
    static var termsURL: URL? { SharedConfig.url("TERMS_URL") }
    static var privacyURL: URL? { SharedConfig.url("PRIVACY_URL") }
}

/// Where a paywall was opened from. Decides its opening line, and is logged.
enum PaywallSource: String, Identifiable {
    /// Tapping Lock without a plan. For most people, where the free trial starts.
    case lock
    /// Blocking more apps while locked.
    case apps
    /// Turning the daily allowance down or off while locked.
    case allowance
    /// Settings.
    case settings
    /// The "plan ended" card on the home screen.
    case home

    var id: String { rawValue }
}

/// One thing on the paywall, with every string taken from the store.
struct PaywallPlan: Identifiable, Equatable {
    enum Kind { case annual, monthly, lifetime }

    let kind: Kind
    let package: Package
    /// "$19.99", in the buyer's currency and locale.
    let price: String
    /// "year", "month", "3 months". Nil for lifetime.
    let period: String?
    /// "7 days" when a free trial is on offer and this Apple ID can still use it.
    let trial: String?
    /// Whole percent saved against twelve months of the monthly plan. Annual only.
    var savePercent: Int?

    var id: String { package.identifier }

    static func == (a: PaywallPlan, b: PaywallPlan) -> Bool {
        a.id == b.id && a.price == b.price && a.trial == b.trial && a.savePercent == b.savePercent
    }

    /// "$19.99 / year", or "$39.99 once".
    var priceLine: String {
        period.map { "\(price) / \($0)" } ?? "\(price) once"
    }

    /// The terms Apple asks for, in one sentence.
    var terms: String {
        guard let period else {
            return "One payment of \(price). Not a subscription, nothing renews."
        }
        let renews = "Renews automatically every \(period) until you cancel. Cancel any time in your Apple ID settings, at least 24 hours before it renews."
        if let trial {
            return "Free for \(trial), then \(price) per \(period). \(renews)"
        }
        return "\(price) per \(period). \(renews)"
    }
}

/// The plan: what the server says this person may do, and the store calls
/// that change it.
///
/// The server is the source of truth (`entitlements`, enforced inside the lock
/// RPCs). This class never decides access from the store alone. It only uses
/// the store's answer to know when to ask the server to look again.
///
/// It is consulted in exactly one kind of place: where this person starts or
/// tightens their own lock. Nothing a keyholder does comes through here.
@MainActor
final class EntitlementManager: ObservableObject {
    /// From the last server snapshot.
    @Published private(set) var entitlement: Entitlement?
    /// What the paywall offers, in order: annual, monthly, lifetime.
    @Published private(set) var plans: [PaywallPlan] = []
    @Published private(set) var loadingPlans = false
    /// A purchase or restore is in flight.
    @Published private(set) var working = false
    /// Something to tell the person on the paywall. Never an alert.
    @Published var message: String?

    /// Set by AppState: fetch a fresh snapshot.
    var refreshServer: () async -> Void = {}

    private let api = SupabaseService.shared
    private var userID: UUID?

    /// May this person start or tighten their own lock? With no answer from the
    /// server yet, yes: the server refuses if it disagrees, and that opens the paywall.
    var canStartLock: Bool { entitlement?.canStartLock ?? true }

    /// Is the plan part of the app yet? False until the server enforces it.
    var isEnforced: Bool { entitlement?.enforced ?? false }

    /// Purchases need the RevenueCat key from Config.xcconfig.
    var storeAvailable: Bool { !SharedConfig.revenueCatKey.isEmpty }

    // MARK: Lifecycle

    /// The store account is always the signed-in Supabase user, never an
    /// anonymous one, so every purchase belongs to an account.
    func signedIn(userID: UUID) async {
        self.userID = userID
        guard storeAvailable else { return }
        let id = userID.uuidString.lowercased()
        if Purchases.isConfigured {
            if Purchases.shared.appUserID != id {
                _ = try? await Purchases.shared.logIn(id)
            }
        } else {
            Purchases.logLevel = .warn
            Purchases.configure(withAPIKey: SharedConfig.revenueCatKey, appUserID: id)
        }
    }

    func signedOut() async {
        userID = nil
        entitlement = nil
        plans = []
        guard storeAvailable, Purchases.isConfigured, !Purchases.shared.isAnonymous else { return }
        _ = try? await Purchases.shared.logOut()
    }

    func update(from snapshot: Snapshot) {
        if entitlement != snapshot.entitlement { entitlement = snapshot.entitlement }
    }

    /// App came to the front. If the store says there is a plan and the server
    /// doesn't know yet (a renewal, a purchase on another device), ask the
    /// server to look again.
    func onForeground() async {
        guard isEnforced, !canStartLock, storeAvailable, Purchases.isConfigured else { return }
        guard let info = try? await Purchases.shared.customerInfo(),
              info.entitlements[Billing.entitlementID]?.isActive == true else { return }
        await syncServer(attempts: 1)
    }

    // MARK: Paywall

    func loadPlans() async {
        guard storeAvailable, Purchases.isConfigured else {
            message = "Purchases aren't available in this build."
            return
        }
        loadingPlans = plans.isEmpty
        defer { loadingPlans = false }
        do {
            // Whichever offering is current in RevenueCat. Swapping price sets
            // or running an experiment changes this without an app update.
            guard let offering = try await Purchases.shared.offerings().current else {
                message = "Plans aren't available right now. Try again in a moment."
                return
            }
            var packages: [(kind: PaywallPlan.Kind, package: Package)] = []
            if let package = offering.annual { packages.append((.annual, package)) }
            if let package = offering.monthly { packages.append((.monthly, package)) }
            if let package = offering.lifetime { packages.append((.lifetime, package)) }

            let eligibility = await Purchases.shared.checkTrialOrIntroDiscountEligibility(
                productIdentifiers: packages.map { $0.package.storeProduct.productIdentifier })

            var built: [PaywallPlan] = packages.map { item in
                let product = item.package.storeProduct
                var trial: String?
                if let intro = product.introductoryDiscount, intro.paymentMode == .freeTrial,
                   eligibility[product.productIdentifier]?.status == .eligible {
                    trial = Self.length(intro.subscriptionPeriod)
                }
                return PaywallPlan(kind: item.kind, package: item.package, price: product.localizedPriceString,
                                   period: product.subscriptionPeriod.map(Self.every), trial: trial)
            }
            if let annual = built.firstIndex(where: { $0.kind == .annual }),
               let monthly = built.first(where: { $0.kind == .monthly }) {
                built[annual].savePercent = Self.savePercent(
                    annual: built[annual].package.storeProduct.price,
                    monthly: monthly.package.storeProduct.price)
            }
            plans = built
            if built.isEmpty { message = "Plans aren't available right now. Try again in a moment." }
        } catch {
            message = "Couldn't load plans. Check your connection and try again."
        }
    }

    /// Buys a plan. True once the server agrees this person may lock.
    func purchase(_ plan: PaywallPlan) async -> Bool {
        guard !working else { return false }
        working = true
        message = nil
        defer { working = false }
        do {
            let result = try await Purchases.shared.purchase(package: plan.package)
            if result.userCancelled { return false }
            return await confirmWithServer()
        } catch {
            message = "The purchase didn't go through. You haven't been charged."
            return false
        }
    }

    /// Restore Purchases. True when a plan was found.
    func restore() async -> Bool {
        guard storeAvailable, Purchases.isConfigured, !working else { return false }
        working = true
        message = nil
        defer { working = false }
        await api.logEvent("restore")
        do {
            let info = try await Purchases.shared.restorePurchases()
            guard info.entitlements[Billing.entitlementID]?.isActive == true else {
                message = "No purchases found for this Apple ID."
                return false
            }
            return await confirmWithServer()
        } catch {
            message = "Couldn't restore. Check your connection and try again."
            return false
        }
    }

    private func confirmWithServer() async -> Bool {
        await syncServer(attempts: 4)
        if canStartLock { return true }
        message = "Your purchase went through. It's taking a moment to show up here. Pull down on the home screen to refresh."
        return false
    }

    /// Asks the server to re-read the plan from the store, then refreshes.
    /// The store's own notification usually lands within seconds as well.
    private func syncServer(attempts: Int) async {
        for attempt in 0..<attempts {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            try? await api.syncPlan()
            await refreshServer()
            if canStartLock { return }
        }
    }

    // MARK: Wording, all derived from the store product

    /// "year", "month", "3 months": what follows "per" or "every".
    static func every(_ period: SubscriptionPeriod) -> String {
        let unit = unitName(period.unit, plural: period.value != 1)
        return period.value == 1 ? unit : "\(period.value) \(unit)"
    }

    /// "7 days", "1 month": how long a trial lasts.
    static func length(_ period: SubscriptionPeriod) -> String {
        if period.unit == .week { return "\(period.value * 7) days" }
        return "\(period.value) \(unitName(period.unit, plural: period.value != 1))"
    }

    private static func unitName(_ unit: SubscriptionPeriod.Unit, plural: Bool) -> String {
        let name: String
        switch unit {
        case .day: name = "day"
        case .week: name = "week"
        case .month: name = "month"
        case .year: name = "year"
        @unknown default: name = "period"
        }
        return plural ? name + "s" : name
    }

    /// 1 − annual / (12 × monthly), in whole percent, from live prices. Nil when
    /// it isn't a real saving.
    static func savePercent(annual: Decimal, monthly: Decimal) -> Int? {
        let yearOfMonths = NSDecimalNumber(decimal: monthly).doubleValue * 12
        let year = NSDecimalNumber(decimal: annual).doubleValue
        guard yearOfMonths > 0, year > 0, year < yearOfMonths else { return nil }
        let percent = Int(((1 - year / yearOfMonths) * 100).rounded(.down))
        return percent >= 5 ? percent : nil
    }
}

// MARK: - How the plan reads in Settings and on Home

extension Entitlement {
    /// "Free trial, ends 9 Dec 2026", "Keyholder+, renews 2 Dec 2027", "Lifetime".
    var summary: String {
        let date = expiresAt.map { $0.formatted(date: .abbreviated, time: .omitted) }
        switch status {
        case .lifetime:
            return "Lifetime"
        case .trialing:
            guard let date else { return "Free trial" }
            return willRenew == false ? "Free trial, ends \(date)" : "Free trial, then renews \(date)"
        case .active:
            guard let date else { return Billing.planName }
            return willRenew == false ? "\(Billing.planName), ends \(date)" : "\(Billing.planName), renews \(date)"
        case .billingIssue:
            return date.map { "Payment didn't go through. Plan runs until \($0)" } ?? "Payment didn't go through"
        case .expired:
            return date.map { "Ended \($0)" } ?? "Ended"
        case .none:
            return "No plan"
        }
    }

    /// There is a subscription in the App Store to manage.
    var hasSubscription: Bool {
        status == .trialing || status == .active || status == .billingIssue
    }
}
