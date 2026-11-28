import SwiftUI

struct RootView: View {
    @EnvironmentObject private var state: AppState
    /// The welcome pages are shown once per phone.
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false

    var body: some View {
        Group {
            switch state.phase {
            case .loading:
                loading
            case .signedOut:
                // Someone who tapped an invite link already knows why they're here.
                if !hasSeenWelcome && state.pendingInviteCode == nil {
                    WelcomeView { hasSeenWelcome = true }
                } else {
                    SignInView()
                }
            case .signedIn:
                if state.showSignUpOffer {
                    // Just signed up: the offer, once, with "Not now".
                    if state.snapshot == nil { loading } else { SignUpOfferView() }
                } else {
                    HomeView()
                }
            }
        }
        .onChange(of: state.phase) { _, phase in
            // Having signed in once, the welcome pages have done their job.
            if phase == .signedIn { hasSeenWelcome = true }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
    }

    private var loading: some View {
        ProgressView()
            .tint(Theme.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NightSky())
    }
}

// MARK: - Small shared pieces

/// Live countdown such as "17h 22m".
struct Countdown: View {
    let until: Date
    let offset: TimeInterval
    var prefix: String = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date.addingTimeInterval(offset)
            let remaining = max(0, until.timeIntervalSince(now))
            Text(prefix + StreakState.format(remaining))
                .monospacedDigit()
        }
    }
}

extension Date {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var shortTime: String { Self.timeFormatter.string(from: self) }
    var shortDateTime: String { Self.dateTimeFormatter.string(from: self) }
}
