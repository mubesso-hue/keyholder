import SwiftUI
import StoreKit

/// Your account: who you're signed in as, Keyholder Plus, a copy of your
/// data, the legal pages, signing out, and deleting the account.
struct AccountView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var plus: PlusStore
    @Environment(\.openURL) private var openURL

    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var managingSubscription = false
    @State private var plusNote: String?
    @State private var exported: URL?
    @State private var showDiagnostics = false

    private var isLocked: Bool { state.isLockedHere }
    /// Asked to be deleted while locked: it goes when the lock is over.
    private var deletionPending: Bool { state.snapshot?.me.deletionRequestedAt != nil }
    private var holderName: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "Your keyholder") }
    private var hasSubscription: Bool { state.snapshot?.access?.isRenewingSubscription == true }
    private var holdsLockedKeys: Bool {
        state.snapshot?.held.contains { $0.block?.isActive == true } ?? false
    }

    var body: some View {
        NightPage {
            Text("Account")
                .font(Theme.title(40))
                .accessibilityAddTraits(.isHeader)
                .followsSky()
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 24) {
                who
                plusSection
                data
                help
                leave
                if showDiagnostics { diagnostics }
                version
            }
            .padding(.top, 20)
            .padding(.bottom, NightSky.groundHeight)
        }
        .manageSubscriptionsSheet(isPresented: $managingSubscription)
        .onChange(of: managingSubscription) { _, showing in
            // Back from Apple's page: a change of plan or a cancellation shows up here.
            if !showing { Task { await state.syncPlus() } }
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await state.signOut() } }
        }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(isLocked ? String(localized: "Delete when my lock ends") : String(localized: "Delete account and data"), role: .destructive) {
                Task { _ = await state.deleteAccount() }
            }
            if hasSubscription {
                Button("Cancel my subscription first") { managingSubscription = true }
            }
            Button("Keep my account", role: .cancel) {}
        } message: {
            Text(deleteWarning)
        }
    }

    // MARK: Sections

    private var who: some View {
        PanelSection(String(localized: "Signed in")) {
            InfoRow(String(localized: "Name"), state.snapshot?.me.displayName ?? "")
            RowDivider()
            InfoRow(String(localized: "Sign-in"), "Apple")
            if let since = state.snapshot?.me.createdAt {
                RowDivider()
                InfoRow(String(localized: "Member since"), since.formatted(.dateTime.day().month(.abbreviated).year()))
            }
        }
    }

    /// What this account has, and where to change it. Hidden while Keyholder
    /// Plus isn't asked for and there's nothing to show.
    @ViewBuilder
    private var plusSection: some View {
        if let access = state.snapshot?.access, access.enforced || access.source != .none || access.status != nil {
            PanelSection(String(localized: "Keyholder Plus"), footer: plusFooter(access)) {
                FittedRow {
                    Text("Plan").font(Theme.sans(16))
                } trailing: {
                    Text(access.summary)
                        .font(Theme.sans(15, .semibold))
                        .foregroundStyle(access.status == .billingIssue ? Theme.allowance : Theme.text)
                }
                .frame(minHeight: 50)
                if access.source == .subscription {
                    RowDivider()
                    row(String(localized: "Manage subscription")) { manage(access) }
                }
                if isLocked && !access.hasAccess && plus.isAvailable {
                    RowDivider()
                    row(String(localized: "Renew Keyholder Plus")) { state.sheet = .plus }
                }
                if plus.isAvailable {
                    RowDivider()
                    row(plus.working ? String(localized: "Checking…") : String(localized: "Restore purchases")) { Task { await restore() } }
                        .disabled(plus.working)
                }
            }
            .tourAnchor(.subscription)
        }
    }

    private func plusFooter(_ access: AccessState) -> String {
        if let plusNote { return plusNote }
        switch access.source {
        case .subscription where access.status == .billingIssue:
            return String(localized: "Apple couldn't take the payment. Update your payment method in Manage subscription to keep locking.")
        case .subscription:
            if access.willRenew {
                return String(localized: "Only locking your own phone needs it. Cancel in Manage subscription; it runs until the date shown.")
            }
            return isLocked
                ? String(localized: "It won't renew: it runs until the date shown. Then your lock ends too, once your emergency unlock wait is over.")
                : String(localized: "It won't renew: it runs until the date shown. Holding keys stays free.")
        case .lifetime:
            return String(localized: "Yours for good. Nothing more to pay.")
        case .grant:
            return String(localized: "You have free access. Nothing to pay.")
        case .none:
            if isLocked {
                if let block = state.snapshot?.block, block.endsForPlus, let endsAt = block.breakGlassEndsAt {
                    return String(localized: "Without it, your lock ends \(endsAt.shortDateTime). Renew it to keep your lock. Holding keys stays free.")
                }
                return String(localized: "Without it, your lock ends once your emergency unlock wait is over. Holding keys stays free.")
            }
            return String(localized: "Locking your own phone needs Keyholder Plus; the plans show when you tap Lock. Holding keys stays free.")
        }
    }

    /// Apple's page for App Store subscriptions; the store's own page otherwise.
    private func manage(_ access: AccessState) {
        if let url = access.management, url.host?.hasSuffix("apple.com") == false {
            openURL(url)
        } else {
            managingSubscription = true
        }
    }

    private func restore() async {
        plusNote = nil
        switch await plus.restore() {
        case .some(true):
            await state.syncPlus()
            if state.snapshot?.access?.hasPlus != true {
                plusNote = String(localized: "Found it. It shows here as soon as Keyholder catches up, usually within a minute.")
            }
        case .some(false):
            plusNote = String(localized: "No Keyholder Plus purchase found for this Apple ID.")
        case .none:
            plusNote = String(localized: "The App Store isn't answering. Check your connection and try again.")
        }
    }

    private var data: some View {
        PanelSection(String(localized: "Your data"), footer: String(localized: "Everything Keyholder stores about you, as a file. Which apps you block is not in it: that never leaves your iPhone.")) {
            if let exported {
                ShareLink(item: exported) {
                    Text("Share the file")
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                .buttonStyle(TextActionStyle(size: 16, weight: .regular))
            } else {
                row(state.busy ? String(localized: "Preparing…") : String(localized: "Download my data")) {
                    Task { exported = await state.exportData() }
                }
                .disabled(state.busy)
            }
        }
    }

    private var help: some View {
        PanelSection(String(localized: "Help")) {
            if !SharedConfig.supportEmail.isEmpty,
               let mail = URL(string: "mailto:\(SharedConfig.supportEmail)?subject=Keyholder") {
                row(String(localized: "Contact support")) { openURL(mail) }
                RowDivider()
            }
            if let terms = SharedConfig.siteURL("terms") {
                row(String(localized: "Terms of Use")) { openURL(terms) }
                RowDivider()
            }
            if let privacy = SharedConfig.siteURL("privacy") {
                row(String(localized: "Privacy Policy")) { openURL(privacy) }
                RowDivider()
            }
            // Something is always here, so the section is never empty.
            Text("Is someone pressuring you with this app? Emergency unlock and removing a keyholder are always yours to use. Nobody can switch them off.")
                .font(Theme.label)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
        }
    }

    private var leave: some View {
        PanelSection(footer: leaveFooter) {
            row(String(localized: "Sign out"), color: Theme.danger) { confirmSignOut = true }
                .disabled(isLocked)
            RowDivider()
            if deletionPending {
                row(String(localized: "Keep my account"), color: Theme.text) { Task { await state.keepAccount() } }
                    .disabled(state.busy)
            } else {
                row(String(localized: "Delete account"), color: Theme.danger) { confirmDelete = true }
                    .disabled(state.busy)
            }
        }
    }

    private var leaveFooter: String {
        if deletionPending {
            if let endsAt = state.snapshot?.block?.breakGlassEndsAt {
                return String(localized: "Your account will be deleted when your lock ends, \(endsAt.shortDateTime) at the latest. Until then you can keep it.")
            }
            return String(localized: "Your account will be deleted in a moment.")
        }
        if isLocked {
            return String(localized: "You can't sign out while your apps are locked. Deleting your account starts your emergency unlock wait, and the account goes when your lock ends.")
        }
        return String(localized: "Deleting removes your account and everything stored for it, for good.")
    }

    private var deleteWarning: String {
        var parts = [String(localized: "Your account, keys, history and streak are deleted for good. This can't be undone.")]
        if isLocked {
            let hours = state.snapshot?.block?.coolingOffHours ?? 24
            let wait = state.snapshot?.block?.breakGlassEndsAt == nil
                ? String(localized: "Your emergency unlock wait starts now: \(hours) hours.")
                : String(localized: "Your emergency unlock is already counting down.")
            parts.insert(String(localized: "\(wait) \(holderName) is told and can unlock you sooner. Your account is deleted when your lock ends, and you can keep it until then."), at: 0)
        }
        if holdsLockedKeys {
            parts.append(String(localized: "People whose key you hold are unlocked and told that you left."))
        }
        if hasSubscription {
            parts.append(String(localized: "Keyholder Plus is billed by Apple and is not cancelled by deleting: cancel it first, or it keeps renewing."))
        }
        return parts.joined(separator: " ")
    }

    private var version: some View {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return Text("Keyholder \(short) (\(build))")
            .font(Theme.small)
            .foregroundStyle(.skyMuted)
            .followsSky()
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            // For support: hold to show what the phone knows about itself.
            .onLongPressGesture { showDiagnostics.toggle() }
            .accessibilityHint("Hold to show diagnostics")
    }

    private var diagnostics: some View {
        PanelSection(String(localized: "Diagnostics")) {
            HStack {
                Text("Device").font(Theme.body).foregroundStyle(.skyMuted)
                Spacer()
                Text(SharedStore.deviceID.map { String($0.prefix(8)) } ?? String(localized: "not registered"))
                    .font(Theme.pixel(14))
            }
            .frame(minHeight: 46)
            RowDivider()
            HStack {
                Text("Shielding").font(Theme.body).foregroundStyle(.skyMuted)
                Spacer()
                Text(ShieldController.isShielding ? String(localized: "Yes") : String(localized: "No")).font(Theme.body)
            }
            .frame(minHeight: 46)
            RowDivider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Last extension event").font(Theme.body).foregroundStyle(.skyMuted)
                Text(SharedStore.lastExtensionEvent ?? String(localized: "none"))
                    .font(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                if let free = SharedStore.monitorMemoryLow {
                    Text(verbatim: String(format: "min. %.1f MB", Double(free) / 1_048_576))
                        .font(Theme.label)
                        .foregroundStyle(.skyMuted)
                }
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: Pieces

    private func row(_ label: String, color: Color = Theme.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        }
        .buttonStyle(TextActionStyle(color: color, size: 16, weight: .regular))
    }
}
