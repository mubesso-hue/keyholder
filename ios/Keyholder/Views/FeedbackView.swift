import SwiftUI

/// What a message from the feedback page is about.
enum FeedbackKind: String, CaseIterable, Identifiable {
    case bug, idea
    var id: String { rawValue }

    var label: String {
        switch self {
        case .bug: String(localized: "Something's wrong")
        case .idea: String(localized: "An idea")
        }
    }

    var placeholder: String {
        switch self {
        case .bug: String(localized: "What happened, and what did you expect?")
        case .idea: String(localized: "What would make Keyholder better for you?")
        }
    }
}

/// "Help make it better": a bug report or an idea, written in the app and
/// saved with the account. Settings › Report a bug or suggest an idea.
struct FeedbackView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var writing: Bool

    @State private var kind: FeedbackKind = .bug
    @State private var message = ""
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?

    /// The server takes up to 4,000 characters.
    private static let limit = 4000

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NightPage {
            TitleText(String(localized: "Help make it *better*"))
                .padding(.top, 8)
            Text("Tell us what went wrong or what you'd like. Every message is read.")
                .font(Theme.body)
                .foregroundStyle(.skyMuted)
                .fixedSize(horizontal: false, vertical: true)
                .followsSky()
                .padding(.top, 8)

            HStack(spacing: 8) {
                ForEach(FeedbackKind.allCases) { choice in
                    kindButton(choice)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 24)

            editor
                .padding(.top, 14)

            Button {
                Task { await send() }
            } label: {
                Text(sending ? String(localized: "Sending…") : String(localized: "Send"))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(trimmed.isEmpty || sending)
            .followsSky()
            .padding(.top, 16)

            if let failure {
                Text(failure)
                    .font(Theme.small)
                    .foregroundStyle(.skyDanger)
                    .fixedSize(horizontal: false, vertical: true)
                    .followsSky()
                    .padding(.top, 10)
                    .padding(.horizontal, 4)
            }

            if sent {
                sentNote
                    .padding(.top, 16)
            } else {
                Text("Sent with your app version, iOS version and iPhone model. For a reply, use Contact support in Account.")
                    .font(Theme.small)
                    .foregroundStyle(.skyMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .followsSky()
                    .padding(.top, 10)
                    .padding(.horizontal, 4)
            }

            Spacer(minLength: NightSky.groundHeight)
        }
        .onChange(of: message) { _, text in
            if text.count > Self.limit { message = String(text.prefix(Self.limit)) }
            if !text.isEmpty { sent = false }
            failure = nil
        }
    }

    // MARK: Parts

    /// "Something's wrong" | "An idea": the chosen one is filled.
    private func kindButton(_ choice: FeedbackKind) -> some View {
        let selected = kind == choice
        return Button {
            kind = choice
        } label: {
            Text(choice.label)
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(selected ? Theme.night : Theme.text)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                // Both as tall as the taller one, when large text takes two lines.
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Theme.accent : Theme.panel))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The text box, with a placeholder that follows the choice.
    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if message.isEmpty {
                Text(kind.placeholder)
                    .font(Theme.sans(16))
                    .foregroundStyle(Theme.disabled)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            TextEditor(text: $message)
                .font(Theme.sans(16))
                .foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden)
                .focused($writing)
                .accessibilityLabel(kind.placeholder)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .frame(minHeight: 200, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
        .contentShape(Rectangle())
        .onTapGesture { writing = true }
    }

    /// The mint "Sent. Thank you!" note, in place of the footer.
    private var sentNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.night)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.success))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sent. Thank you!")
                    .font(Theme.sans(15, .semibold))
                    .foregroundStyle(Theme.success)
                Text("It's on its way. You can send another whenever you like.")
                    .font(Theme.sans(15))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
        .accessibilityElement(children: .combine)
    }

    // MARK: Sending

    private func send() async {
        let text = trimmed
        guard !text.isEmpty, !sending else { return }
        sending = true
        failure = nil
        defer { sending = false }
        if let problem = await state.sendFeedback(kind: kind, message: text) {
            // The message stays in the box, to send again.
            failure = problem
        } else {
            writing = false
            message = ""
            sent = true
        }
    }
}
