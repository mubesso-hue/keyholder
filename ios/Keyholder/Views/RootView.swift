import SwiftUI

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var sky: SkyClock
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
                // Signed in, the sky follows the sun. Everything before is night.
                HomeView()
                    .environment(\.skyLook, sky.look)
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

    /// The day something ends, in a sentence: "Saturday, January 2". With the
    /// time once it is less than a day away.
    func deadline(from now: Date) -> String {
        let day = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        return formatted(timeIntervalSince(now) < 86_400 ? day.hour().minute() : day)
    }
}
