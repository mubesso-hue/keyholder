import SwiftUI
import AuthenticationServices
import CryptoKit
import Security
import StoreKit

/// Sign up or sign in. One button: Apple makes the account the first time
/// and signs you in every time after.
struct SignInView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var subscriptions: SubscriptionStore
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @State private var nonce = ""

    private var invited: Bool { state.pendingInviteCode != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("keyholder")
                    .font(Theme.pixel(18))
                    .tracking(0.5)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !invited {
                    Button("How it works") { hasSeenWelcome = false }
                        .buttonStyle(TextActionStyle(color: Theme.muted, size: 15))
                        .frame(minHeight: 44)
                }
            }
            .frame(height: 44)

            Spacer(minLength: 16)

            PixelArt(.bear, scale: 5)
                .padding(.bottom, 14)
            TitleText(invited ? "You're *invited*" : "Start *here*")
            Text(invited
                 ? "Sign in to see who it's from and what they're asking."
                 : "One tap makes your account. No email, no password.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            offer
                .padding(.top, 20)

            Spacer(minLength: 16)

            SignInWithAppleButton(.continue) { request in
                nonce = Nonce.random()
                request.requestedScopes = [.fullName]
                request.nonce = Nonce.sha256(nonce)
            } onCompletion: { result in
                switch result {
                case .success(let authorization):
                    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                          let tokenData = credential.identityToken,
                          let token = String(data: tokenData, encoding: .utf8) else {
                        state.errorMessage = "Apple did not return a sign-in token."
                        return
                    }
                    // Apple only sends the name on the very first sign-in.
                    let name = [credential.fullName?.givenName, credential.fullName?.familyName]
                        .compactMap { $0 }
                        .joined(separator: " ")
                    // Kept by the server only to revoke the Apple sign-in if the account is deleted.
                    let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
                    Task {
                        await state.signIn(idToken: token, nonce: nonce, fullName: name.isEmpty ? nil : name,
                                           authorizationCode: code)
                    }
                case .failure(let error):
                    if (error as? ASAuthorizationError)?.code != .canceled {
                        state.errorMessage = Self.message(for: error)
                    }
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(state.busy)

            LegalLinks(prefix: "By continuing you agree to the")
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                // Clear of the ground strip.
                .padding(.bottom, NightSky.groundHeight)
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NightSky())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .task { await subscriptions.loadProducts() }
    }

    /// What it costs, before anyone signs up. Prices come from the App Store;
    /// until they have loaded, only what is always true is said.
    private var offer: some View {
        VStack(alignment: .leading, spacing: 0) {
            offerRow(.key, "Holding a key is free", "Always. For as many people as you like.")
            if !invited, let monthly = subscriptions.monthly {
                RowDivider()
                offerRow(.lock, subscriptions.eligibleForTrial && monthly.freeTrialLength != nil
                         ? "Locking your apps: \(monthly.freeTrialLength ?? "7 days") free"
                         : "Locking your apps",
                         priceLine(monthly: monthly))
            }
            RowDivider()
            offerRow(.bearHead, "Private by design",
                     "Your keyholder sees your streak, your requests and whether your block is on. Never which apps.")
        }
        .panel(radius: 18, padding: 16)
    }

    private func priceLine(monthly: Product) -> String {
        let then = subscriptions.eligibleForTrial && monthly.freeTrialLength != nil ? "Then " : ""
        if let yearly = subscriptions.yearly {
            return "\(then)\(monthly.pricePerPeriod) or \(yearly.pricePerPeriod). You choose after signing in, and can skip it."
        }
        return "\(then)\(monthly.pricePerPeriod). You choose after signing in, and can skip it."
    }

    private func offerRow(_ sprite: PixelSprite, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PixelArt(sprite, scale: 2, tint: Theme.text)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.sans(16, .semibold))
                Text(detail)
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    /// Apple's own errors read "AuthorizationError error 1000". Say what to do instead.
    static func message(for error: Error) -> String {
        switch (error as? ASAuthorizationError)?.code {
        case .unknown?:
            // Most often: the iPhone isn't signed in to an Apple Account, or the
            // account doesn't have two-factor authentication turned on.
            return "Sign in with Apple isn't available on this iPhone right now. Open Settings and check that you're signed in to your Apple Account at the top, with two-factor authentication on, then try again."
        case .failed?, .invalidResponse?, .notHandled?:
            return "Apple couldn't finish signing you in. Check your connection and try again."
        default:
            return error.localizedDescription
        }
    }
}

enum Nonce {
    static func random(length: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        precondition(status == errSecSuccess, "Unable to generate nonce")
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
