import SwiftUI

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController

    var body: some View {
        Group {
            switch state.phase {
            case .loading:
                ProgressView()
                    .tint(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(NightSky())
            case .signedOut:
                SignInView()
            case .signedIn:
                if !screenTime.isAuthorized && !state.skippedPermission {
                    PermissionView()
                } else {
                    HomeView()
                }
            }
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
    var shortTime: String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: self)
    }

    var shortDateTime: String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: self)
    }
}
