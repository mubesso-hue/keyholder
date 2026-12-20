import Foundation
import RevenueCat

/// Keyholder Plus through RevenueCat: the plans on sale, buying, restoring.
///
/// RevenueCat knows this account by its Supabase user id, lowercased. Who may
/// lock is decided by the server (`Snapshot.access`), which hears from
/// RevenueCat itself; after a purchase or a restore the app only asks it to
/// look now (billing-sync). Nothing here grants access.
///
/// Without REVENUECAT_PUBLIC_KEY in Config.xcconfig this stays off: nothing
/// can be bought, and the rest of the app works as before.
@MainActor
final class PlusStore: ObservableObject {
    /// The entitlement every Keyholder Plus product unlocks, in RevenueCat.
    static let entitlementID = "plus"

    enum Outcome: Equatable {
        case purchased
        case cancelled
        /// Waiting for approval (Ask to Buy) or a payment check.
        case pending
        case failed(String)
    }

    /// One choice on the paywall, priced by the App Store for this person.
    struct Plan: Identifiable {
        let id: String
        /// What RevenueCat sells. Nil only for the App Store screenshot samples.
        let package: Package?
        /// "Yearly", "Monthly", "Lifetime".
        let title: String
        /// "Save 16%": what Yearly saves over twelve months of Monthly, in this
        /// store. Nil when it saves under 5% or there is no Monthly to compare.
        let badge: String?
        /// "$1.67 a month, billed annually", "Billed monthly", "Pay once, keep it".
        /// Smaller than the price: Apple wants the amount billed to stand out most.
        let detail: String
        /// The amount billed, the biggest price on the row: "$19.99".
        let price: String
        /// Under the price: "a year", "a month", "once".
        let unit: String
        /// The free trial's length ("1 week"), when this person can have it.
        let trial: String?
        /// Everything that will be charged, in full, for under the button.
        let terms: String
        let isSubscription: Bool
    }

    /// The current offering's packages: yearly, monthly, lifetime, then any others.
    @Published private(set) var plans: [Plan] = []
    @Published private(set) var loading = false
    /// The plans couldn't be loaded (no connection, or nothing set up yet).
    @Published private(set) var loadFailed = false
    @Published private(set) var working = false

    /// Called when RevenueCat's view of `plus` on this phone changes: bought,
    /// restored, renewed, ended. With whether it is now active.
    var onChange: ((Bool) async -> Void)?

    private var updates: Task<Void, Never>?
    private var lastActive: Bool?

    /// Whether RevenueCat is set up in this build.
    var isAvailable: Bool {
        #if DEBUG
        if storeShotPlans { return true }
        #endif
        return Purchases.isConfigured
    }

    #if DEBUG
    /// Set by `showStoreShotPlans()`: the plans are samples, not the App Store's.
    private var storeShotPlans = false

    /// The paywall for the App Store review screenshot (StoreShots.swift):
    /// the launch prices in US dollars, with the free week, instead of asking
    /// the App Store. Nothing can be bought from them.
    func showStoreShotPlans() {
        storeShotPlans = true
        func usd(cents: Int) -> String { (Decimal(cents) / 100).formatted(.currency(code: "USD")) }
        let week = String(localized: "1 week")
        plans = [
            Self.subscriptionPlan(id: "$rc_annual", package: nil, title: String(localized: "Yearly"),
                                  price: usd(cents: 1999), every: String(localized: "a year"),
                                  detail: String(localized: "\(usd(cents: 167)) a month, billed annually"),
                                  badge: Self.saveBadge(percent: 16), trial: week),
            Self.subscriptionPlan(id: "$rc_monthly", package: nil, title: String(localized: "Monthly"),
                                  price: usd(cents: 199), every: String(localized: "a month"),
                                  detail: String(localized: "Billed monthly"), badge: nil, trial: week),
            Self.lifetimePlan(id: "$rc_lifetime", package: nil, title: String(localized: "Lifetime"),
                              price: usd(cents: 4999)),
        ]
    }
    #endif

    // MARK: Account

    /// Signs in to RevenueCat as this account. Safe to call again.
    func start(userID: UUID) async {
        let key = SharedConfig.revenueCatAPIKey
        guard !key.isEmpty else { return }
        let appUserID = userID.uuidString.lowercased()
        if !Purchases.isConfigured {
            Purchases.configure(withAPIKey: key, appUserID: appUserID)
        } else if Purchases.shared.appUserID != appUserID {
            lastActive = nil
            plans = []
            _ = try? await Purchases.shared.logIn(appUserID)
        }
        if updates == nil {
            updates = Task { [weak self] in
                for await info in Purchases.shared.customerInfoStream {
                    await self?.received(info)
                }
            }
        }
    }

    /// Signs out of RevenueCat: after signing out, or deleting the account.
    func stop() async {
        updates?.cancel()
        updates = nil
        lastActive = nil
        plans = []
        guard Purchases.isConfigured, !Purchases.shared.isAnonymous else { return }
        _ = try? await Purchases.shared.logOut()
    }

    private func received(_ info: CustomerInfo) async {
        let active = info.entitlements[Self.entitlementID]?.isActive == true
        guard active != lastActive else { return }
        lastActive = active
        await onChange?(active)
    }

    // MARK: Plans

    func loadPlans() async {
        #if DEBUG
        if storeShotPlans { return }
        #endif
        guard isAvailable, !loading else { return }
        loading = true
        loadFailed = false
        defer { loading = false }
        do {
            let offerings = try await Purchases.shared.offerings()
            let packages = (offerings.current?.availablePackages ?? []).sorted { Self.rank($0) < Self.rank($1) }
            let eligibility = await Purchases.shared.checkTrialOrIntroDiscountEligibility(packages: packages)
            let monthly = packages.first { $0.packageType == .monthly }?.storeProduct
            plans = packages.map {
                Self.plan($0, trialEligible: eligibility[$0]?.status == .eligible, monthly: monthly)
            }
            loadFailed = plans.isEmpty
        } catch {
            loadFailed = true
        }
    }

    // MARK: Buying

    func purchase(_ plan: Plan) async -> Outcome {
        guard Purchases.isConfigured, let package = plan.package else {
            return .failed(String(localized: "Purchases aren't available right now."))
        }
        working = true
        defer { working = false }
        do {
            let result = try await Purchases.shared.purchase(package: package)
            if result.userCancelled { return .cancelled }
            let active = result.customerInfo.entitlements[Self.entitlementID]?.isActive == true
            return active ? .purchased : .pending
        } catch {
            switch (error as NSError).code {
            case ErrorCode.purchaseCancelledError.rawValue:
                return .cancelled
            case ErrorCode.paymentPendingError.rawValue:
                return .pending
            default:
                return .failed(String(localized: "The App Store didn't finish the purchase. Nothing was charged. Try again."))
            }
        }
    }

    /// "Restore purchases". True if this Apple ID has Keyholder Plus, false if
    /// not, nil if the App Store couldn't be asked.
    func restore() async -> Bool? {
        guard Purchases.isConfigured else { return nil }
        working = true
        defer { working = false }
        guard let info = try? await Purchases.shared.restorePurchases() else { return nil }
        return info.entitlements[Self.entitlementID]?.isActive == true
    }

    // MARK: Words

    private static func rank(_ package: Package) -> Int {
        switch package.packageType {
        case .annual: return 0
        case .monthly: return 1
        case .lifetime: return 2
        default: return 3
        }
    }

    private static func title(_ package: Package) -> String {
        switch package.packageType {
        case .annual: return String(localized: "Yearly")
        case .monthly: return String(localized: "Monthly")
        case .lifetime: return String(localized: "Lifetime")
        case .weekly: return String(localized: "Weekly")
        case .sixMonth: return String(localized: "6 months")
        case .threeMonth: return String(localized: "3 months")
        case .twoMonth: return String(localized: "2 months")
        default: return package.storeProduct.localizedTitle
        }
    }

    private static func plan(_ package: Package, trialEligible: Bool, monthly: StoreProduct?) -> Plan {
        let product = package.storeProduct
        let price = format(product.price, like: product) ?? product.localizedPriceString
        guard let period = product.subscriptionPeriod else {
            // A one-time purchase: lifetime.
            return lifetimePlan(id: package.identifier, package: package, title: title(package), price: price)
        }
        let cadence = Self.every(period)
        var detail = "\(price) \(cadence)"
        var badge: String?
        if period.unit == .year && period.value == 1 {
            // Per month, from the same price and in the same format as the
            // price itself, rounded to the nearest cent.
            if let perMonth = format(product.price / 12, like: product) {
                detail = String(localized: "\(perMonth) a month, billed annually")
            }
            if let monthly, monthly.currencyCode == product.currencyCode, monthly.price > 0 {
                let saving = 1 - NSDecimalNumber(decimal: product.price / (monthly.price * 12)).doubleValue
                if saving >= 0.05 { badge = saveBadge(percent: Int((saving * 100).rounded(.down))) }
            }
        } else if period.unit == .month && period.value == 1 {
            detail = String(localized: "Billed monthly")
        }
        var trial: String?
        if trialEligible, let intro = product.introductoryDiscount, intro.paymentMode == .freeTrial {
            trial = length(intro.subscriptionPeriod, times: intro.numberOfPeriods)
        }
        return subscriptionPlan(id: package.identifier, package: package, title: title(package), price: price,
                                every: cadence, detail: detail, badge: badge, trial: trial)
    }

    /// An amount in this product's currency and storefront format ("19,99 €", "$1.67").
    private static func format(_ amount: Decimal, like product: StoreProduct) -> String? {
        product.priceFormatter?.string(from: NSDecimalNumber(decimal: amount))
    }

    /// "Save 16%".
    static func saveBadge(percent: Int) -> String {
        String(localized: "Save \(percent)%")
    }

    /// A subscription's row and the terms under the button.
    private static func subscriptionPlan(id: String, package: Package?, title: String, price: String,
                                         every: String, detail: String, badge: String?, trial: String?) -> Plan {
        let perPeriod = "\(price) \(every)"
        let renewal = String(localized: "Renews automatically unless you cancel at least 24 hours before the period ends.")
        let terms = trial.map { String(localized: "\($0) free, then \(perPeriod). \(renewal)") } ?? "\(perPeriod). \(renewal)"
        return Plan(id: id, package: package, title: title, badge: badge, detail: detail, price: price,
                    unit: every, trial: trial, terms: terms, isSubscription: true)
    }

    /// The lifetime purchase's row and terms.
    private static func lifetimePlan(id: String, package: Package?, title: String, price: String) -> Plan {
        Plan(id: id, package: package, title: title, badge: nil, detail: String(localized: "Pay once, keep it"),
             price: price, unit: String(localized: "once"), trial: nil,
             terms: String(localized: "\(price), paid once. Not a subscription: nothing renews."),
             isSubscription: false)
    }

    /// "a month", "a year", "every 3 months".
    static func every(_ period: SubscriptionPeriod) -> String {
        if period.unit == .day && period.value == 7 { return String(localized: "a week") }
        let n = period.value
        switch period.unit {
        case .day: return n == 1 ? String(localized: "a day") : String(localized: "every \(n) days")
        case .week: return n == 1 ? String(localized: "a week") : String(localized: "every \(n) weeks")
        case .month: return n == 1 ? String(localized: "a month") : String(localized: "every \(n) months")
        case .year: return n == 1 ? String(localized: "a year") : String(localized: "every \(n) years")
        @unknown default: return n == 1 ? String(localized: "a period") : String(localized: "every \(n) periods")
        }
    }

    /// "1 week", "3 days", "1 month".
    static func length(_ period: SubscriptionPeriod, times count: Int) -> String {
        var total = period.value * max(count, 1)
        var unit = period.unit
        if unit == .day && total % 7 == 0 {
            unit = .week
            total /= 7
        }
        switch unit {
        case .day: return total == 1 ? String(localized: "1 day") : String(localized: "\(total) days")
        case .week: return total == 1 ? String(localized: "1 week") : String(localized: "\(total) weeks")
        case .month: return total == 1 ? String(localized: "1 month") : String(localized: "\(total) months")
        case .year: return total == 1 ? String(localized: "1 year") : String(localized: "\(total) years")
        @unknown default: return total == 1 ? String(localized: "1 period") : String(localized: "\(total) periods")
        }
    }
}
