import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

/// Sign up or sign in. One button: Apple makes the account the first time
/// and signs you in every time after.
struct SignInView: View {
    @EnvironmentObject private var state: AppState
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

            // The button below never leaves the screen: on a small iPhone the
            // words get closer together, then scroll.
            ViewThatFits(in: .vertical) {
                intro(compact: false)
                intro(compact: true)
                ScrollView { intro(compact: true) }
                    .scrollIndicators(.hidden)
            }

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
                        state.errorMessage = String(localized: "Apple did not return a sign-in token.")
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

            LegalLinks(prefix: String(localized: "By continuing you agree to the"))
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
    }

    /// Everything between the header and the button. Compact: closer together,
    /// without the big bear.
    private func intro(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: compact ? 8 : 16)

            if !compact {
                PixelArt(.bear, scale: 5)
                    .padding(.bottom, 14)
            }
            TitleText(invited ? String(localized: "You're *invited*") : String(localized: "Start *here*"),
                      size: compact ? 40 : 48)
            Text(invited
                 ? String(localized: "Sign in to see who it's from and what they're asking.")
                 : String(localized: "One tap makes your account. No email, no password."))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, compact ? 4 : 8)

            offer(compact: compact)
                .padding(.top, compact ? 12 : 20)

            Spacer(minLength: compact ? 12 : 16)
        }
    }

    /// What it costs, before anyone signs up. Prices come from the App Store,
    /// and are shown at Lock, before anything is charged.
    private func offer(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            offerRow(.key, "Holding a key is free", "Always. For as many people as you like.", compact: compact)
            if !invited {
                RowDivider()
                offerRow(.lock, "Locking your phone: Keyholder Plus",
                         "Monthly, yearly, or once for good. You see the prices when you first lock.", compact: compact)
            }
            RowDivider()
            offerRow(.bearHead, "Private by design",
                     "Your keyholder sees your streak, your requests and whether your block is on. Never which apps.", compact: compact)
        }
        .padding(.vertical, compact ? -6 : 0)
        .panel(radius: 18, padding: 16)
    }

    private func offerRow(_ sprite: PixelSprite, _ title: LocalizedStringKey, _ detail: LocalizedStringKey,
                          compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PixelArt(sprite, scale: 2, tint: Theme.text)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.sans(16, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 7 : 10)
        .accessibilityElement(children: .combine)
    }

    /// Apple's own errors read "AuthorizationError error 1000". Say what to do instead.
    static func message(for error: Error) -> String {
        switch (error as? ASAuthorizationError)?.code {
        case .unknown?:
            // Most often: the iPhone isn't signed in to an Apple Account, or the
            // account doesn't have two-factor authentication turned on.
            return String(localized: "Sign in with Apple isn't available on this iPhone right now. Open Settings and check that you're signed in to your Apple Account at the top, with two-factor authentication on, then try again.")
        case .failed?, .invalidResponse?, .notHandled?:
            return String(localized: "Apple couldn't finish signing you in. Check your connection and try again.")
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
