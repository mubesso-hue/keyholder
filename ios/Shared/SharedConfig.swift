import Foundation

/// Values injected from Config.xcconfig into each target's Info.plist, so the
/// app and all three extensions read the same configuration.
enum SharedConfig {
    static var appGroupID: String { info("APP_GROUP_ID") }
    static var supabaseAnonKey: String { info("SUPABASE_ANON_KEY") }

    static var supabaseURL: URL {
        guard let url = URL(string: info("SUPABASE_URL")), url.host != nil else {
            fatalError("SUPABASE_URL is not set in Config.xcconfig")
        }
        return url
    }

    /// Base URL for edge functions: https://<project>.supabase.co/functions/v1
    static var functionsURL: URL {
        supabaseURL.appendingPathComponent("functions").appendingPathComponent("v1")
    }

    /// The site invite links live on, e.g. "keyholder.app". A placeholder until
    /// the site is deployed; see `InviteLink`.
    static var inviteHost: String { info("INVITE_HOST") }

    /// Pages on the site. Nil until the site is deployed (see `inviteHost`).
    static func siteURL(_ page: String) -> URL? {
        let host = inviteHost.trimmingCharacters(in: .whitespaces).lowercased()
        guard !host.isEmpty, !host.hasSuffix(".invalid") else { return nil }
        return URL(string: "https://\(host)/\(page)")
    }

    /// Where "Contact support" writes to.
    static var supportEmail: String { info("SUPPORT_EMAIL") }

    /// The Terms of Use and Privacy Policy, linked wherever something is for sale.
    static let termsURL = URL(string: "https://keyholderlock.com/terms")!
    static let privacyURL = URL(string: "https://keyholderlock.com/privacy")!

    /// RevenueCat's public SDK key for this app (appl_…). Empty: purchases are
    /// off and everything else works.
    static var revenueCatAPIKey: String {
        info("REVENUECAT_PUBLIC_KEY").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func info(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
    }
}
