import SwiftUI
import StoreKit

/// Your account: who you're signed in as, a copy of your data, the legal
/// pages, signing out, and deleting the account.
struct AccountView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.openURL) private var openURL

    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var managingSubscription = false
    @State private var exported: URL?
    @State private var showDiagnostics = false

    private var isLocked: Bool { state.isLockedHere }
    /// Asked to be deleted while locked: it goes when the lock is over.
    private var deletionPending: Bool { state.snapshot?.me.deletionRequestedAt != nil }
    private var holderName: String { state.snapshot?.keyholder?.profile.displayName ?? "Your keyholder" }
    private var hasSubscription: Bool {
        guard let kind = state.snapshot?.access?.kind else { return false }
        return [.trial, .active, .grace].contains(kind)
    }
    private var holdsLockedKeys: Bool {
        state.snapshot?.held.contains { $0.block?.isActive == true } ?? false
    }

    var body: some View {
        NightPage {
            Text("Account")
                .font(Theme.title(40))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 24) {
                who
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
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await state.signOut() } }
        }
        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(isLocked ? "Delete when my lock ends" : "Delete account and data", role: .destructive) {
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
        PanelSection("Signed in") {
            InfoRow("Name", state.snapshot?.me.displayName ?? "")
            RowDivider()
            InfoRow("Sign-in", "Apple")
            if let since = state.snapshot?.me.createdAt {
                RowDivider()
                InfoRow("Member since", since.formatted(.dateTime.day().month(.abbreviated).year()))
            }
        }
    }

    private var data: some View {
        PanelSection("Your data", footer: "Everything Keyholder stores about you, as a file. Which apps you block is not in it: that never leaves your iPhone.") {
            if let exported {
                ShareLink(item: exported) {
                    Text("Share the file")
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                }
                .buttonStyle(TextActionStyle(size: 16, weight: .regular))
            } else {
                row(state.busy ? "Preparing…" : "Download my data") {
                    Task { exported = await state.exportData() }
                }
                .disabled(state.busy)
            }
        }
    }

    private var help: some View {
        PanelSection("Help") {
            if !SharedConfig.supportEmail.isEmpty,
               let mail = URL(string: "mailto:\(SharedConfig.supportEmail)?subject=Keyholder") {
                row("Contact support") { openURL(mail) }
                RowDivider()
            }
            if let terms = SharedConfig.siteURL("terms") {
                row("Terms of Use") { openURL(terms) }
                RowDivider()
            }
            if let privacy = SharedConfig.siteURL("privacy") {
                row("Privacy Policy") { openURL(privacy) }
                RowDivider()
            }
            // Something is always here, so the section is never empty.
            Text("Is someone pressuring you with this app? Emergency unlock and removing a keyholder are always yours to use. Nobody can switch them off.")
                .font(Theme.label)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
        }
    }

    private var leave: some View {
        PanelSection(footer: leaveFooter) {
            row("Sign out", color: Theme.danger) { confirmSignOut = true }
                .disabled(isLocked)
            RowDivider()
            if deletionPending {
                row("Keep my account", color: Theme.text) { Task { await state.keepAccount() } }
                    .disabled(state.busy)
            } else {
                row("Delete account", color: Theme.danger) { confirmDelete = true }
                    .disabled(state.busy)
            }
        }
    }

    private var leaveFooter: String {
        if deletionPending {
            if let endsAt = state.snapshot?.block?.breakGlassEndsAt {
                return "Your account will be deleted when your lock ends, \(endsAt.shortDateTime) at the latest. Until then you can keep it."
            }
            return "Your account will be deleted in a moment."
        }
        if isLocked {
            return "You can't sign out while your apps are locked. Deleting your account starts your emergency unlock wait, and the account goes when your lock ends."
        }
        return "Deleting removes your account and everything stored for it, for good."
    }

    private var deleteWarning: String {
        var parts = ["Your account, keys, history and streak are deleted for good. This can't be undone."]
        if isLocked {
            let hours = state.snapshot?.block?.coolingOffHours ?? 24
            let wait = state.snapshot?.block?.breakGlassEndsAt == nil
                ? "Your emergency unlock wait starts now: \(hours) hours."
                : "Your emergency unlock is already counting down."
            parts.insert("\(wait) \(holderName) is told and can unlock you sooner. Your account is deleted when your lock ends, and you can keep it until then.", at: 0)
        }
        if holdsLockedKeys {
            parts.append("People whose key you hold are unlocked and told that you left.")
        }
        if hasSubscription {
            parts.append("Your subscription is billed by Apple and is not cancelled by deleting: cancel it first, or it keeps renewing.")
        }
        return parts.joined(separator: " ")
    }

    private var version: some View {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return Text("Keyholder \(short) (\(build))")
            .font(Theme.small)
            .foregroundStyle(Theme.disabled)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            // For support: hold to show what the phone knows about itself.
            .onLongPressGesture { showDiagnostics.toggle() }
            .accessibilityHint("Hold to show diagnostics")
    }

    private var diagnostics: some View {
        PanelSection("Diagnostics") {
            HStack {
                Text("Device").font(Theme.body).foregroundStyle(Theme.muted)
                Spacer()
                Text(SharedStore.deviceID.map { String($0.prefix(8)) } ?? "not registered")
                    .font(Theme.pixel(14))
            }
            .frame(minHeight: 46)
            RowDivider()
            HStack {
                Text("Shielding").font(Theme.body).foregroundStyle(Theme.muted)
                Spacer()
                Text(ShieldController.isShielding ? "Yes" : "No").font(Theme.body)
            }
            .frame(minHeight: 46)
            RowDivider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Last extension event").font(Theme.body).foregroundStyle(Theme.muted)
                Text(SharedStore.lastExtensionEvent ?? "none")
                    .font(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: Pieces

    private func row(_ label: String, color: Color = Theme.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        }
        .buttonStyle(TextActionStyle(color: color, size: 16, weight: .regular))
    }
}
