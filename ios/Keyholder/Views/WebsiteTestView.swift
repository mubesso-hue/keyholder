import SwiftUI
import StoreKit
import FamilyControls
import ManagedSettings

// A TEST, not a feature: does Screen Time block a website in every browser,
// or only in Safari? Shown in TestFlight builds only (Settings, last row), in
// English only, and not translated on purpose. It uses its own ManagedSettings
// store, so it never touches the lock's shields; Remove clears it.
// To be removed (or turned into the real feature) once the answer is known.

extension ManagedSettingsStore.Name {
    static let websiteTest = Self("keyholder.websitetest")
}

enum BuildChannel {
    /// True in TestFlight builds, and in Debug builds outside the store
    /// screenshots and UI tests. False in App Store builds.
    static func showsTests() async -> Bool {
        #if DEBUG
        return !ProcessInfo.processInfo.arguments.contains("-StoreShot")
        #else
        guard let result = try? await AppTransaction.shared else { return false }
        switch result {
        case .verified(let transaction), .unverified(let transaction, _):
            return transaction.environment == .sandbox
        }
        #endif
    }
}

struct WebsiteTestView: View {
    private let store = ManagedSettingsStore(named: .websiteTest)

    @AppStorage("websiteTest.addresses") private var addresses = "wikipedia.org"
    @State private var picked = FamilyActivitySelection()
    @State private var picking = false
    @State private var filtered: [String] = []
    @State private var shieldedCount = 0
    @State private var note: String?

    var body: some View {
        NightPage {
            TitleText("Website *test*")
                .padding(.top, 8)
            Text(verbatim: "For testing only. This page has its own Screen Time settings: it never changes your lock, and Remove everything clears it. After each step, open the site in Safari, then in Chrome, and note what each one shows.")
                .font(Theme.body)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .followsSky()
                .padding(.top, 8)

            if AuthorizationCenter.shared.authorizationStatus != .approved {
                Text(verbatim: "Screen Time access is off for Keyholder, so nothing here can work.")
                    .font(Theme.label)
                    .foregroundStyle(.skyDanger)
                    .followsSky()
                    .padding(.top, 12)
            }

            filterSection.padding(.top, 24)
            shieldSection.padding(.top, 16)

            Button {
                store.clearAllSettings()
                note = "Removed. Both tests are off."
                refresh()
            } label: {
                Text(verbatim: "Remove everything")
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true, onSky: true))
            .padding(.top, 20)

            if let note {
                Text(verbatim: note)
                    .font(Theme.label)
                    .foregroundStyle(.skySuccess)
                    .fixedSize(horizontal: false, vertical: true)
                    .followsSky()
                    .padding(.top, 12)
            }
        }
        .onAppear(perform: refresh)
        .familyActivityPicker(isPresented: $picking, selection: $picked)
    }

    // MARK: 1. Apple's website filter, by address

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "1 · Apple's website filter")
                .font(Theme.sans(17, .semibold))
            Text(verbatim: "The same list as Settings › Screen Time › Content & Privacy › Never Allow. One address per line, like wikipedia.org.")
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextField(text: $addresses, axis: .vertical) { Text(verbatim: "wikipedia.org") }
                .lineLimit(3...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.night))
            Button {
                let domains = Self.domains(in: addresses)
                store.webContent.blockedByFilter = domains.isEmpty
                    ? nil
                    : .specific(Set(domains.map { WebDomain(domain: $0) }))
                note = domains.isEmpty ? "No address to block." : "Filter on for: \(domains.joined(separator: ", "))."
                refresh()
            } label: {
                Text(verbatim: "Block these addresses")
            }
            .buttonStyle(PrimaryButtonStyle())
            Text(verbatim: filtered.isEmpty ? "Now: off" : "Now: \(filtered.joined(separator: ", "))")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
        }
        .panel()
    }

    // MARK: 2. Website shields, picked in Apple's list

    private var shieldSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "2 · Website shields")
                .font(Theme.sans(17, .semibold))
            Text(verbatim: "Websites picked in Apple's list (the ones Safari has visited), shown with Keyholder's own page. On that page tap Close only: its main button would ask your keyholder for time.")
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                picking = true
            } label: {
                Text(verbatim: picked.webDomainTokens.isEmpty
                     ? "Pick websites"
                     : "Picked: \(picked.webDomainTokens.count) website(s)")
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
            Button {
                store.shield.webDomains = picked.webDomainTokens.isEmpty ? nil : picked.webDomainTokens
                note = picked.webDomainTokens.isEmpty
                    ? "Pick at least one website first."
                    : "Shield on for \(picked.webDomainTokens.count) website(s)."
                refresh()
            } label: {
                Text(verbatim: "Shield picked websites")
            }
            .buttonStyle(PrimaryButtonStyle())
            Text(verbatim: shieldedCount == 0 ? "Now: off" : "Now: \(shieldedCount) website(s)")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
        }
        .panel()
    }

    // MARK: Helpers

    private func refresh() {
        if case .some(.specific(let domains)) = store.webContent.blockedByFilter {
            filtered = domains.compactMap(\.domain).sorted()
        } else {
            filtered = []
        }
        shieldedCount = store.shield.webDomains?.count ?? 0
    }

    /// "https://www.Example.com/page" → "www.example.com"; one per line.
    static func domains(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isNewline || $0 == "," || $0 == " " })
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespaces).lowercased()
                for prefix in ["https://", "http://"] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
                if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
                return s
            }
            .filter { $0.contains(".") }
    }
}
