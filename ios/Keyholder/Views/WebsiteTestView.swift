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
    @Environment(\.openURL) private var openURL

    @AppStorage("websiteTest.addresses") private var addresses = "wikipedia.org"
    /// Build 25: Apple's second filter mode (.auto: the listed sites plus
    /// Apple's adult-site filter), in case Safari ignores .specific.
    @AppStorage("websiteTest.auto") private var autoMode = false
    @State private var picked = FamilyActivitySelection()
    @State private var picking = false
    @State private var filtered: [String] = []
    @State private var shieldedCount = 0
    @State private var note: String?

    var body: some View {
        NightPage {
            TitleText("Website *test*")
                .padding(.top, 8)
            Text(verbatim: "For testing only. This page has its own Screen Time settings: it never changes your lock, and Remove everything clears it. After each step, use the two Open buttons and note what Safari and Chrome each show.")
                .font(Theme.body)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if AuthorizationCenter.shared.authorizationStatus != .approved {
                Text(verbatim: "Screen Time access is off for Keyholder, so nothing here can work.")
                    .font(Theme.label)
                    .foregroundStyle(Theme.danger)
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
                    .foregroundStyle(Theme.success)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
        .onAppear(perform: refresh)
        // Apple's picker opened with .familyActivityPicker came up blank in
        // build 24; this is how the app's own app picker opens it.
        .sheet(isPresented: $picking) { WebsitePickerSheet(selection: $picked) }
    }

    // MARK: 1. Apple's website filter, by address

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "1 · Apple's website filter")
                .font(Theme.sans(17, .semibold))
            Text(verbatim: "The same list as Settings › Screen Time › Content & Privacy › Never Allow. One address per line, like wikipedia.org. The www. version is added for you.")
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
            Toggle(isOn: $autoMode) {
                Text(verbatim: "Mode B: also turn on Apple's adult-site filter (try it if mode A doesn't block in Safari)")
                    .font(Theme.label)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Theme.accent)
            Button {
                let domains = Self.withWWW(Self.domains(in: addresses))
                let set = Set(domains.map { WebDomain(domain: $0) })
                store.webContent.blockedByFilter = domains.isEmpty ? nil : (autoMode ? .auto(set, except: []) : .specific(set))
                note = domains.isEmpty
                    ? "No address to block."
                    : "Filter on (mode \(autoMode ? "B" : "A")) for: \(domains.joined(separator: ", "))."
                refresh()
            } label: {
                Text(verbatim: "Block these addresses")
            }
            .buttonStyle(PrimaryButtonStyle())
            Text(verbatim: filtered.isEmpty ? "Now: off" : "Now: \(filtered.joined(separator: ", "))")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
            openButtons
        }
        .panel()
    }

    // MARK: Open the first address in each browser

    private var openButtons: some View {
        let first = Self.domains(in: addresses).first ?? "wikipedia.org"
        return HStack(spacing: 8) {
            Button {
                open("x-safari-https://\(first)", browser: "Safari")
            } label: {
                Text(verbatim: "Open in Safari")
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
            Button {
                open("googlechromes://\(first)", browser: "Chrome")
            } label: {
                Text(verbatim: "Open in Chrome")
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
        }
    }

    private func open(_ link: String, browser: String) {
        guard let url = URL(string: link) else { return }
        openURL(url) { opened in
            if !opened { note = "\(browser) didn't open. Is it installed?" }
        }
    }

    // MARK: 2. Website shields, picked in Apple's list

    private var shieldSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "2 · Website shields")
                .font(Theme.sans(17, .semibold))
            Text(verbatim: "Websites picked in Apple's list, shown with Keyholder's own page. In the list, scroll to the very bottom: Websites holds the sites you've opened in Safari. If a category comes up blank, use the search field instead. On Keyholder's page tap Close only: its main button would ask your keyholder for time.")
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
        switch store.webContent.blockedByFilter {
        case .some(.specific(let domains)):
            filtered = domains.compactMap(\.domain).sorted()
        case .some(.auto(let domains, _)):
            filtered = ["mode B"] + domains.compactMap(\.domain).sorted()
        default:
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

    /// wikipedia.org → wikipedia.org, www.wikipedia.org (once each).
    static func withWWW(_ domains: [String]) -> [String] {
        var out: [String] = []
        for d in domains {
            for v in [d, d.hasPrefix("www.") ? String(d.dropFirst(4)) : "www." + d] where !out.contains(v) {
                out.append(v)
            }
        }
        return out
    }
}

/// Apple's picker, opened the way the app's own app picker opens it.
private struct WebsitePickerSheet: View {
    @Binding var selection: FamilyActivitySelection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            FamilyActivityPicker(
                headerText: "Scroll to the very bottom: Websites lists the sites you've opened in Safari.",
                footerText: nil,
                selection: $selection)
                .background(Theme.night.ignoresSafeArea())
                .navigationTitle(Text(verbatim: "Pick websites"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Text(verbatim: "Done") }
                    }
                }
        }
    }
}
