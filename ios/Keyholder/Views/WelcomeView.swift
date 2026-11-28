import SwiftUI

/// Three pages before sign-up: what Keyholder is, who it's for, how it works.
/// Shown once, to someone who hasn't signed in on this phone before.
struct WelcomeView: View {
    /// Called when the person is ready to sign up.
    let onDone: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pageCount = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("keyholder")
                    .font(Theme.pixel(18))
                    .tracking(0.5)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Skip") { onDone() }
                    .buttonStyle(TextActionStyle(color: Theme.muted, size: 15))
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            }
            .frame(height: 44)
            .padding(.horizontal, 24)
            .padding(.top, 4)

            TabView(selection: $page) {
                what.tag(0)
                who.tag(1)
                how.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack(spacing: 18) {
                HStack(spacing: 6) {
                    ForEach(0..<pageCount, id: \.self) { i in
                        Rectangle()
                            .fill(i == page ? Theme.allowance : Theme.divider)
                            .frame(width: 8, height: 8)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Page \(page + 1) of \(pageCount)")

                Button(page == pageCount - 1 ? "Get started" : "Next") {
                    if page == pageCount - 1 {
                        onDone()
                    } else {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { page += 1 }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.horizontal, 24)
            // Clear of the ground strip.
            .padding(.bottom, NightSky.groundHeight + 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NightSky())
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    // MARK: Pages

    private var what: some View {
        page {
            PixelArt(.bear, scale: 6)
                .padding(.bottom, 8)
            TitleText("Phone *down*\nLook *up*")
            Text("Keyholder locks the apps that eat your time. Someone you trust holds the key, so the way back in isn't yours to tap.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var who: some View {
        page {
            TitleText("For when limits\n*don't hold*", size: 44)
            Text("If you've set a limit and tapped “Ignore Limit” anyway, this is for you.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                row(.lock, "You choose what to block", "A few apps, or everything except the ones you need.")
                RowDivider()
                row(.key, "A friend holds the key", "A partner, a sibling, a flatmate. Holding a key is free.")
                RowDivider()
                row(.bearHead, "They never see your apps", "Only how many you block, and when you ask for time.")
            }
            .panel(radius: 18, padding: 16)
            .padding(.top, 8)
        }
    }

    private var how: some View {
        page {
            TitleText("How it *works*", size: 44)
            VStack(alignment: .leading, spacing: 0) {
                step(1, "Invite your keyholder", "Send one link. They accept in a minute.")
                RowDivider()
                step(2, "Lock your apps", "Add a daily allowance if you want a little each day.")
                RowDivider()
                step(3, "Need a moment? Ask", "They give you time from their phone, or say no.")
            }
            .panel(radius: 18, padding: 16)
            HStack(alignment: .top, spacing: 12) {
                PixelArt(.emergency, scale: 2)
                    .frame(width: 28, height: 28)
                Text("There is always a way out. Emergency unlock ends your block without your keyholder, after a wait you choose.")
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    // MARK: Pieces

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func row(_ sprite: PixelSprite, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PixelArt(sprite, scale: 2, tint: Theme.text)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.sans(16, .semibold))
                Text(detail)
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(Theme.pixel(18))
                .foregroundStyle(Theme.night)
                .frame(width: 28, height: 28)
                .background(Rectangle().fill(Theme.allowance))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.sans(16, .semibold))
                Text(detail)
                    .font(Theme.label)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(title). \(detail)")
    }
}
