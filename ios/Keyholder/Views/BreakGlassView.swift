import SwiftUI

struct BreakGlassView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        let block = state.snapshot?.block
        let holder = state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder")
        let hours = block?.coolingOffHours ?? 24
        let endsAt = state.serverNow.addingTimeInterval(TimeInterval(hours) * 3600)

        NavigationStack {
            FillOrScroll {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 12) {
                        PixelArt(.emergency, scale: 4)
                        TitleText(String(localized: "Emergency *unlock*"), size: 40)
                    }

                    if let pendingEnd = block?.breakGlassEndsAt {
                        Countdown(until: pendingEnd, offset: state.clockOffset, prefix: String(localized: "Ends in "))
                            .font(Theme.sans(22, .semibold))
                        if block?.endsForPlus == true {
                            // Started because Keyholder Plus ended: only renewing stops it.
                            Text("Your Keyholder Plus has ended, so your lock ends then. \(holder) knows. Renew it to keep your lock and your streak.")
                                .foregroundStyle(.skyMuted)
                            Spacer()
                            Button("Renew Keyholder Plus") { state.sheet = .plus }
                                .buttonStyle(PrimaryButtonStyle())
                                .disabled(state.busy)
                        } else {
                            Text("Already started. \(holder) knows. Cancel to keep your streak.")
                                .foregroundStyle(.skyMuted)
                            Spacer()
                            Button("Cancel emergency unlock") {
                                Task {
                                    await state.cancelBreakGlass()
                                    dismiss()
                                }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(state.busy)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            row("clock", "Your block ends at \(endsAt.shortDateTime), in \(hours) hours.")
                            row("bell.fill", "\(holder) is told right now, and again when it completes.")
                            row("flame", "Your streak resets when it completes. Your record stays.")
                            row("arrow.uturn.backward", "Cancel any time before then and nothing is lost.")
                            row("hand.raised", "\(holder) can cut the wait short by unlocking you.")
                            if state.snapshot?.held.contains(where: { $0.profile.id == state.snapshot?.keyholder?.profile.id }) == true {
                                row("person.2", "You are in a mutual pact. Completing this also lifts \(holder)'s block.")
                            }
                        }
                        .font(Theme.body)

                        Spacer()

                        Button("Start the \(hours) hour wait") { confirming = true }
                            .buttonStyle(DangerButtonStyle())
                            .disabled(state.busy)
                        .confirmationDialog("Start the \(hours) hour wait?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Start emergency unlock", role: .destructive) {
                                Task {
                                    await state.startBreakGlass()
                                    dismiss()
                                }
                            }
                        } message: {
                            Text("\(holder) will be notified immediately.")
                        }
                    }
                }
                .padding(24)
            }
            .background(Theme.night.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .nightSheet()
    }

    private func row(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(Theme.emergency)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
