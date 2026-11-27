import SwiftUI
import FamilyControls

/// Asks for Screen Time access. Keyholder-only users can skip it.
struct PermissionView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @State private var requesting = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            PixelArt(.bear, scale: 4)
            TitleText("Screen Time *access*", size: 40)
            VStack(alignment: .leading, spacing: 12) {
                Label("Keyholder uses Apple's Screen Time to block the apps you choose.", systemImage: "lock.shield")
                Label("Apple never shows us which apps you picked. We only see counts.", systemImage: "eye.slash")
                Label("Turning this off later in Settings ends your block and tells your keyholder.", systemImage: "bell")
            }
            .font(Theme.body)
            .foregroundStyle(Theme.muted)
            Spacer()

            Button {
                requesting = true
                Task {
                    await screenTime.requestAuthorization()
                    requesting = false
                }
            } label: {
                if requesting {
                    ProgressView().tint(Theme.night)
                } else {
                    Text("Allow Screen Time access")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(requesting)

            Button("I'm only holding keys for now") {
                state.skippedPermission = true
            }
            .buttonStyle(TextActionStyle(size: 14))
            .frame(minHeight: 44)

            if screenTime.status == .denied {
                Text("Access was denied. Enable it under Settings › Screen Time › Apps with Screen Time Access.")
                    .font(Theme.small)
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NightSky())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }
}
