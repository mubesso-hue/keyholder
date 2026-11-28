import Foundation
import StoreKit

/// The App Store side of the subscription: the two products, buying, restoring,
/// and passing every transaction to the server.
///
/// Whether locking is open is decided by the server (`Snapshot.access`), after
/// it has checked Apple's signature. This class never grants anything itself.
@MainActor
final class SubscriptionStore: ObservableObject {
    enum Outcome: Equatable {
        case purchased
        case cancelled
        /// Waiting for approval (Ask to Buy) or a payment check.
        case pending
        case failed(String)
    }

    /// Yearly first.
    @Published private(set) var products: [Product] = []
    /// The products couldn't be loaded (no connection, or not set up yet).
    @Published private(set) var loadFailed = false
    /// Whether this Apple ID can still have the free week.
    @Published private(set) var eligibleForTrial = true
    @Published private(set) var working = false
    /// The Apple ID has a subscription that was bought under another Keyholder account.
    @Published private(set) var ownedByAnotherAccount = false

    /// The signed-in account. Purchases are made for it and nothing else.
    private var userID: UUID?
    private var updates: Task<Void, Never>?
    private let api = SupabaseService.shared
    /// Called after the server recorded something, so the app reloads its state.
    var onChange: (() async -> Void)?

    var monthly: Product? { products.first { $0.id.hasSuffix("monthly") } }
    var yearly: Product? { products.first { $0.id.hasSuffix("yearly") } }

    /// Starts listening for renewals and purchases made outside the app, for
    /// the signed-in account. Safe to call again.
    func start(userID: UUID) {
        self.userID = userID
        if updates == nil {
            updates = Task { [weak self] in
                for await result in Transaction.updates {
                    await self?.handle(result)
                }
            }
        }
        Task {
            await loadProducts()
            await syncEntitlements()
        }
    }

    func stop() {
        updates?.cancel()
        updates = nil
        userID = nil
        ownedByAnotherAccount = false
    }

    func loadProducts() async {
        guard products.isEmpty else { return }
        do {
            let order = SharedConfig.subscriptionProductIDs
            let loaded = try await Product.products(for: order)
            products = loaded.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
            loadFailed = products.isEmpty
            if let subscription = products.first?.subscription {
                eligibleForTrial = await subscription.isEligibleForIntroOffer
            }
        } catch {
            loadFailed = true
        }
    }

    func purchase(_ product: Product) async -> Outcome {
        guard let userID else { return .failed("Sign in first.") }
        working = true
        defer { working = false }
        do {
            // The account token ties the purchase to this account; the server
            // refuses a transaction carrying someone else's.
            let result = try await product.purchase(options: [.appAccountToken(userID)])
            switch result {
            case .success(let verification):
                let recorded = await handle(verification)
                return recorded ? .purchased
                    : .failed("The purchase went through, but we couldn't confirm it yet. It will be picked up shortly; you can also tap Restore purchases.")
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                return .failed("The App Store didn't finish the purchase. Try again.")
            }
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? "The App Store didn't finish the purchase. Try again.")
        }
    }

    /// "Restore purchases": asks the App Store again, then tells the server.
    func restore() async -> Bool {
        working = true
        defer { working = false }
        try? await AppStore.sync()
        return await syncEntitlements()
    }

    /// Sends what this Apple ID currently owns to the server. True if a
    /// subscription for this account was recorded.
    @discardableResult
    func syncEntitlements() async -> Bool {
        var recorded = false
        var foreign = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  SharedConfig.subscriptionProductIDs.contains(transaction.productID) else { continue }
            // Bought in the app under another Keyholder account. A purchase
            // made outside the app (resubscribing in Settings, an offer code)
            // carries no account and is offered to this one.
            if let token = transaction.appAccountToken, token != userID {
                foreign = true
                continue
            }
            if await handle(result) { recorded = true }
        }
        ownedByAnotherAccount = foreign && !recorded
        return recorded
    }

    /// Passes one transaction to the server and finishes it. True when recorded.
    @discardableResult
    private func handle(_ result: VerificationResult<Transaction>) async -> Bool {
        // StoreKit checked the signature on the phone; the server checks it again.
        guard case .verified(let transaction) = result,
              SharedConfig.subscriptionProductIDs.contains(transaction.productID),
              let userID, transaction.appAccountToken == nil || transaction.appAccountToken == userID
        else { return false }

        // Sent every time, not only when the transaction is new: cancelling
        // changes the renewal info without changing the transaction.
        do {
            try await api.verifySubscription(signedTransaction: result.jwsRepresentation,
                                             signedRenewalInfo: await renewalInfo(for: transaction))
            await transaction.finish()
            if let subscription = products.first?.subscription {
                eligibleForTrial = await subscription.isEligibleForIntroOffer
            }
            await onChange?()
            return true
        } catch {
            // Not finished: StoreKit hands it over again at the next launch.
            return false
        }
    }

    /// Whether it will renew, in Apple's signed form. Optional extra for the server.
    private func renewalInfo(for transaction: Transaction) async -> String? {
        guard let group = transaction.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: group) else { return nil }
        for status in statuses {
            if case .verified(let latest) = status.transaction, latest.originalID == transaction.originalID {
                return status.renewalInfo.jwsRepresentation
            }
        }
        return nil
    }
}

extension Product {
    /// "€1.00 a month", "€10.00 a year".
    var pricePerPeriod: String {
        guard let period = subscription?.subscriptionPeriod else { return displayPrice }
        let unit: String
        switch period.unit {
        case .day: unit = period.value == 7 ? "week" : "day"
        case .week: unit = "week"
        case .month: unit = "month"
        case .year: unit = "year"
        @unknown default: unit = "period"
        }
        let count = period.unit == .day && period.value == 7 ? 1 : period.value
        return count == 1 ? "\(displayPrice) a \(unit)" : "\(displayPrice) every \(count) \(unit)s"
    }

    /// The free trial's length in words ("7 days"), if this product has one.
    var freeTrialLength: String? {
        guard let offer = subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let period = offer.period
        let total = period.value * offer.periodCount
        switch period.unit {
        case .day: return total == 1 ? "1 day" : "\(total) days"
        case .week: return total == 1 ? "7 days" : "\(total) weeks"
        case .month: return total == 1 ? "1 month" : "\(total) months"
        case .year: return total == 1 ? "1 year" : "\(total) years"
        @unknown default: return nil
        }
    }
}
