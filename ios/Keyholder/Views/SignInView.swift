import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

struct SignInView: View {
    @EnvironmentObject private var state: AppState
    @State private var nonce = ""

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            PixelArt(.bear, scale: 5)
            Text("keyholder")
                .font(Theme.pixel(28))
                .tracking(1)
            TitleText("Phone *down*\nLook *up*", size: 40)
                .multilineTextAlignment(.center)
            Text("Block the apps that eat your time.\nOnly a friend can give it back.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
            Spacer()

            SignInWithAppleButton(.signIn) { request in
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
                    Task { await state.signIn(idToken: token, nonce: nonce, fullName: name.isEmpty ? nil : name) }
                case .failure(let error):
                    if (error as? ASAuthorizationError)?.code != .canceled {
                        state.errorMessage = Self.message(for: error)
                    }
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text("Your keyholder sees your streak, your requests, and whether your block is on. Nothing else.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                // Clear of the ground strip.
                .padding(.bottom, NightSky.groundHeight)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NightSky())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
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
