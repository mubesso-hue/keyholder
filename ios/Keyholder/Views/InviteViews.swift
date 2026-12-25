import SwiftUI
import UIKit

/// Invite links. With a site configured (`INVITE_HOST` in Config.xcconfig) an
/// invite is `https://<site>/invite/CODE`: iOS opens Keyholder if it is
/// installed, and otherwise the site's page, which leads to the App Store.
/// Without one it falls back to the app's own `keyholder://invite/CODE`.
enum InviteLink {
    /// The configured site, or nil while it is still the placeholder.
    static var host: String? {
        let host = SharedConfig.inviteHost.trimmingCharacters(in: .whitespaces).lowercased()
        return host.isEmpty || host.hasSuffix(".invalid") ? nil : host
    }

    static func url(code: String) -> URL {
        let code = clean(code)
        if let host, let url = URL(string: "https://\(host)/invite/\(code)") { return url }
        return URL(string: "keyholder://invite/\(code)") ?? URL(fileURLWithPath: "/")
    }

    /// The code in either kind of invite link, or nil if the URL is something else.
    static func code(from url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        var found: String?
        if url.scheme?.lowercased() == "keyholder", url.host?.lowercased() == "invite" {
            found = parts.first
        } else if url.scheme?.lowercased() == "https", let host, url.host?.lowercased() == host,
                  parts.count >= 2, parts[0].lowercased() == "invite" {
            found = parts[1]
        }
        guard let found else { return nil }
        let code = clean(found)
        return code.isEmpty ? nil : code
    }

    /// Codes are letters and digits; anything else in a link is dropped.
    static func clean(_ code: String) -> String {
        String(code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(16))
    }
}

/// Create an invite and send it: one link that opens Keyholder, or the
/// download page for someone who doesn't have it yet.
struct InviteView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var mode: InviteMode = .mutual
    @State private var code: String?

    private var hasKeyholder: Bool { state.snapshot?.keyholder != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let code {
                        SendKeyPage(code: code, mode: mode, intro: mode.title + ". " + mode.detail)
                    } else {
                        choose
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(Theme.night.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear { if hasKeyholder { mode = .iHoldYours } }
        }
        .nightSheet()
    }

    // MARK: 1. What kind of key

    @ViewBuilder
    private var choose: some View {
        TitleText(String(localized: "Invite *someone*"), size: 40)
        Text(hasKeyholder
             ? String(localized: "Someone already holds your key, so you can offer to hold theirs.")
             : String(localized: "Pick what you're asking for. They see it before they accept."))
            .foregroundStyle(.skyMuted)
            .fixedSize(horizontal: false, vertical: true)

        VStack(spacing: 10) {
            ForEach(InviteMode.allCases) { option in
                let enabled = option == .iHoldYours || !hasKeyholder
                Button {
                    mode = option
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Rectangle()
                            .fill(option == mode ? Theme.allowance : Theme.divider)
                            .frame(width: 10, height: 10)
                            .padding(.top, 6)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.title).font(Theme.sans(17, .semibold))
                            Text(option.detail)
                                .font(Theme.label)
                                .foregroundStyle(.skyMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(option == mode ? Theme.divider : Theme.panel))
                    .opacity(enabled ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityAddTraits(option == mode ? [.isSelected] : [])
            }
        }

        Button("Create invite") {
            Task { code = await state.createInvite(mode: mode) }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(state.busy)
    }
}

/// Page 2 of an invite: the code, and the link to send. Also for the invite
/// that brings the next keyholder (SwitchKeyholderView).
struct SendKeyPage: View {
    @EnvironmentObject private var state: AppState
    let code: String
    let mode: InviteMode
    /// What the invite is for, under the title.
    let intro: String
    /// When it stops working, if that isn't 7 days from now.
    var expiresAt: Date?
    @State private var copied = false

    var body: some View {
        let link = InviteLink.url(code: code)
        TitleText(String(localized: "Send the *key*"), size: 40)
        Text(intro)
            .foregroundStyle(.skyMuted)
            .fixedSize(horizontal: false, vertical: true)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BearAvatar(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Invite code").font(Theme.small).foregroundStyle(.skyMuted)
                    Text(code)
                        .font(Theme.sans(26, .semibold))
                        .tracking(3)
                        .textSelection(.enabled)
                }
            }
            if InviteLink.host != nil {
                Text(link.absoluteString)
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .panel(radius: 18, padding: 18)

        VStack(spacing: 10) {
            ShareLink(item: message(link: link)) {
                Text("Send invite")
            }
            .buttonStyle(PrimaryButtonStyle())

            Button(copied ? String(localized: "Copied")
                   : (InviteLink.host != nil ? String(localized: "Copy link") : String(localized: "Copy code"))) {
                UIPasteboard.general.string = InviteLink.host != nil ? link.absoluteString : code
                copied = true
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true, onSky: true))
        }

        Text(instructions)
            .font(Theme.small)
            .foregroundStyle(.skyMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var instructions: String {
        if let expiresAt {
            let day = expiresAt.formatted(.dateTime.weekday(.wide).day().month(.wide))
            return InviteLink.host != nil
                ? String(localized: "Tapping the link opens Keyholder on their iPhone. If they don't have the app yet, it shows where to get it; the same link works once it's installed. Valid until \(day).")
                : String(localized: "They open Keyholder, tap Enter a code, and type this code. Valid until \(day).")
        }
        return InviteLink.host != nil
            ? String(localized: "Tapping the link opens Keyholder on their iPhone. If they don't have the app yet, it shows where to get it; the same link works once it's installed. Valid for 7 days.")
            : String(localized: "They open Keyholder, tap Enter a code, and type this code. Valid for 7 days.")
    }

    /// What lands in their messages: one sentence and the link. Without a site
    /// the code is spelled out too, since the app-only link isn't tappable everywhere.
    private func message(link: URL) -> String {
        let name = state.snapshot?.me.displayName ?? String(localized: "A friend")
        let ask: String
        switch mode {
        case .holdMine: ask = String(localized: "\(name) wants you to hold their key on Keyholder.")
        case .iHoldYours: ask = String(localized: "\(name) offered to hold your key on Keyholder.")
        case .mutual: ask = String(localized: "\(name) wants to swap keys with you on Keyholder.")
        }
        if InviteLink.host != nil {
            return String(localized: "\(ask) Tap to accept: \(link.absoluteString)")
        }
        return String(localized: "\(ask) Open Keyholder, tap Enter a code, and type \(code). \(link.absoluteString)")
    }
}

/// Accept an invite: from a link (the code is filled in) or typed by hand.
struct AcceptInviteView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var code: String
    @State private var preview: InvitePreview?
    @State private var lookedUp = false

    init(initialCode: String) {
        _code = State(initialValue: initialCode)
    }

    private var trimmed: String { code.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TitleText(preview == nil ? String(localized: "Enter a *code*") : String(localized: "You're *invited*"), size: 40)

                    HStack(spacing: 12) {
                        TextField("Code", text: $code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(Theme.sans(20, .semibold))
                            .tracking(3)
                            .onChange(of: code) { _, _ in
                                preview = nil
                                lookedUp = false
                            }
                        Button("Look up") { Task { await lookUp() } }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(trimmed.count < 6 || state.busy)
                    }
                    .panel(padding: 14)

                    if let preview {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 12) {
                                BearAvatar(size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preview.inviterName).font(Theme.sans(17, .semibold))
                                    Text(preview.mode.title).font(Theme.label).foregroundStyle(.skyMuted)
                                }
                            }
                            Text(describe(preview))
                                .foregroundStyle(.skyMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            if preview.alreadyLocked == true {
                                Text("They're already locked, so you start as soon as you accept.")
                                    .foregroundStyle(.skyMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if preview.usable {
                                Button("Accept") {
                                    Task {
                                        if await state.acceptInvite(code: trimmed) { dismiss() }
                                    }
                                }
                                .buttonStyle(PrimaryButtonStyle())
                                .disabled(state.busy)
                            } else {
                                Text("This is your own invite. Send it to the person you want to invite.")
                                    .foregroundStyle(Theme.danger)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .panel(radius: 18, padding: 18)
                    } else if lookedUp {
                        Text("No invite found for that code. Check it and try again.")
                            .foregroundStyle(.skyMuted)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(Theme.night.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task {
                if !trimmed.isEmpty { await lookUp() }
            }
        }
        .nightSheet()
    }

    private func lookUp() async {
        preview = await state.previewInvite(code: trimmed)
        lookedUp = true
    }

    private func describe(_ preview: InvitePreview) -> String {
        switch preview.mode {
        case .holdMine: return String(localized: "You would hold \(preview.inviterName)'s key. You decide when they get time.")
        case .iHoldYours: return String(localized: "\(preview.inviterName) would hold your key. Only they can unlock you.")
        case .mutual: return String(localized: "You would hold each other's keys.")
        }
    }
}
