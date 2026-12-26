import SwiftUI

// Choosing websites to block: popular sites as chips, a search over
// Keyholder's own list (WebsiteCatalog), and any address typed in. Used by
// the Lock step and by Settings. While locked, adding blocks a site right
// away and unblocking one asks the keyholder, like apps.

// MARK: - Words

enum WebsiteText {
    /// "3 websites · room for 17 more".
    static func room(_ chosen: [BlockedWebsite]) -> String {
        let room = WebsiteLimits.room(after: chosen)
        if chosen.isEmpty { return String(localized: "No websites yet · room for \(room)") }
        let count = AppChange.websites(chosen.count)
        if room == 0 { return String(localized: "\(count) · the most one lock can hold") }
        return String(localized: "\(count) · room for \(room) more")
    }
}

// MARK: - Pieces

/// A site's initial in a coloured circle: no brand artwork in the app.
struct WebsiteMonogram: View {
    let site: BlockedWebsite
    var size: CGFloat = 30

    private static let colors: [UInt32] = [0xF2A3C8, 0xA6B2D9, 0xF2A3A8, 0x9DB8F2, 0xE6ECFB,
                                           0xF3C977, 0xF3E38A, 0xCBC3F0, 0xA8DDB5]

    private var initial: String {
        site.name.unicodeScalars.first { CharacterSet.alphanumerics.contains($0) }
            .map { String($0).uppercased() } ?? "•"
    }

    /// The same colour for a site every time, on every phone.
    private var color: Color {
        let sum = site.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Color(hex: Self.colors[sum % Self.colors.count])
    }

    var body: some View {
        Text(verbatim: initial)
            .font(Theme.sans(size * 0.45, .bold))
            .foregroundStyle(Theme.night)
            .frame(width: size, height: size)
            .background(Circle().fill(color))
            .accessibilityHidden(true)
    }
}

/// Lays chips out in rows, wrapping when a row is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// A panel of websites, each with something on the right.
struct WebsiteList<Trailing: View>: View {
    let sites: [BlockedWebsite]
    /// Makes each row a button. Only for rows whose right side doesn't act.
    var onTap: ((BlockedWebsite) -> Void)? = nil
    @ViewBuilder let trailing: (BlockedWebsite) -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                if index > 0 { RowDivider() }
                if let onTap {
                    Button { onTap(site) } label: { row(site).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                } else {
                    row(site)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
    }

    private func row(_ site: BlockedWebsite) -> some View {
        HStack(spacing: 12) {
            WebsiteMonogram(site: site)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: site.name)
                    .font(Theme.sans(16))
                    .lineLimit(1)
                // A typed address is its own name: no second line.
                let addresses = site.shownDomains.joined(separator: ", ")
                if addresses != site.name {
                    Text(verbatim: addresses)
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing(site)
        }
        .frame(minHeight: 54)
    }
}

/// The search field, with popular sites underneath until something is typed,
/// then matches from Keyholder's list and the typed address itself.
struct WebsiteSearch: View {
    let chosen: [BlockedWebsite]
    /// Blocked by the running lock: shown as added, can't be taken off here.
    var fixed: Set<String> = []
    let placeholder: String
    let add: (BlockedWebsite) -> Void
    let remove: (BlockedWebsite) -> Void

    @State private var query = ""

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func isChosen(_ site: BlockedWebsite) -> Bool { chosen.contains { $0.id == site.id } }
    private func fits(_ site: BlockedWebsite) -> Bool { WebsiteLimits.fits(site, in: chosen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            if trimmed.isEmpty {
                SectionLabel(String(localized: "Popular"))
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                WrapLayout(spacing: 8) {
                    ForEach(WebsiteCatalog.popular) { chip($0) }
                }
            } else {
                results
            }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            TextField(text: $query, prompt: Text(verbatim: placeholder).foregroundColor(Theme.disabled)) {
                Text(verbatim: placeholder)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.webSearch)
            .submitLabel(.done)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.disabled)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear"))
            }
        }
        .font(Theme.sans(16))
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
    }

    private func chip(_ site: BlockedWebsite) -> some View {
        let on = isChosen(site)
        let canChange = on ? !fixed.contains(site.id) : fits(site)
        return Button {
            if on { remove(site) } else { add(site) }
        } label: {
            HStack(spacing: 7) {
                WebsiteMonogram(site: site, size: 24)
                Text(verbatim: site.name)
                    .font(Theme.sans(14, .medium))
                    .lineLimit(1)
                Image(systemName: on ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(on ? Theme.night : Theme.muted)
            }
            .foregroundStyle(on ? Theme.night : Theme.text)
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(on ? Theme.accent : Theme.panel))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canChange)
        .opacity(!on && !canChange ? 0.45 : 1)
        .accessibilityLabel(Text(verbatim: site.name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private var results: some View {
        let found = WebsiteCatalog.search(trimmed)
        let address = BlockedWebsite.address(from: trimmed)
        let listed = address.map { a in found.contains { $0.domains.contains(a) || $0.domains.contains("www." + a) } } ?? false
        let typed = listed ? nil : address.map(BlockedWebsite.typed)

        if !found.isEmpty {
            SectionLabel(String(localized: "In Keyholder's list"))
                .padding(.top, 18)
                .padding(.bottom, 8)
            WebsiteList(sites: found, onTap: { site in
                if !isChosen(site) && fits(site) { add(site) }
            }) { site in addState(site) }
        }
        if let typed {
            SectionLabel(String(localized: "Not in the list"))
                .padding(.top, 18)
                .padding(.bottom, 8)
            typedRow(typed)
        }
        if found.isEmpty && typed == nil {
            Text("Nothing in Keyholder's list. Type the whole address, like example.com.")
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func addState(_ site: BlockedWebsite) -> some View {
        if isChosen(site) {
            Label("Added", systemImage: "checkmark")
                .labelStyle(TrailingIconLabelStyle())
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(Theme.success)
        } else {
            Text("Add")
                .font(Theme.sans(15, .semibold))
                .foregroundStyle(fits(site) ? Theme.accent : Theme.disabled)
        }
    }

    private func typedRow(_ site: BlockedWebsite) -> some View {
        Button { if !isChosen(site) && fits(site) { add(site) } } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.divider))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Block \(site.name)")
                        .font(Theme.sans(16))
                        .lineLimit(1)
                    Text("and www.\(site.name)")
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                addState(site)
            }
            .frame(minHeight: 54)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Added ✓": the icon after the words.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.font(.system(size: 12, weight: .bold))
        }
    }
}

/// Search, popular sites and the chosen list, free to change: the Lock step,
/// and Settings before locking.
struct WebsiteChooser: View {
    @Binding var chosen: [BlockedWebsite]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WebsiteSearch(chosen: chosen,
                          placeholder: String(localized: "Search or type a website"),
                          add: { site in chosen.append(site) },
                          remove: { site in chosen.removeAll { $0.id == site.id } })
            if !chosen.isEmpty {
                SectionLabel(String(localized: "On your list"))
                    .padding(.top, 22)
                    .padding(.bottom, 8)
                WebsiteList(sites: chosen) { site in
                    Button {
                        chosen.removeAll { $0.id == site.id }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Theme.divider))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove \(site.name)"))
                }
            }
        }
    }
}

/// The daily allowance and given time open the apps, never the websites
/// (ShieldController.applyWebsites: Screen Time can't count minutes on a
/// typed address). Shown wherever websites are chosen, above the search.
struct WebsiteWarning: View {
    let holder: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Theme.allowance).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("Blocked for the whole lock")
                    .font(Theme.sans(14, .semibold))
                Text("Your daily allowance and time \(holder) gives you open your apps, not these websites.")
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.panel))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Settings

/// Settings › Websites to block (before locking) or Blocked websites (locked).
struct WebsitesSheet: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var screenTime: ScreenTimeController
    @Environment(\.dismiss) private var dismiss

    @State private var asking: BlockedWebsite?

    private var locked: Bool { state.snapshot?.block?.isActive == true }
    private var holder: String { state.snapshot?.keyholder?.profile.displayName ?? String(localized: "your keyholder") }
    /// Websites the keyholder has been asked to unblock.
    private var waiting: [String] { state.pendingAppChange?.websitesToOpen ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(locked
                         ? String(localized: "Blocked in Safari, Chrome and every other browser until you're unlocked.")
                         : String(localized: "Blocked the next time you lock, in Safari, Chrome and every other browser. Apple keeps the list on this phone."))
                        .font(Theme.body)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    WebsiteWarning(holder: holder).padding(.top, 16)

                    if locked && !waiting.isEmpty {
                        waitingBanner.padding(.top, 12)
                    }

                    Group {
                        if locked { lockedContent } else { WebsiteChooser(chosen: $screenTime.websites) }
                    }
                    .padding(.top, 18)

                    Text(WebsiteText.room(screenTime.websites))
                        .font(Theme.sans(14, .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.night.ignoresSafeArea())
            .navigationTitle(locked ? String(localized: "Blocked websites") : String(localized: "Websites to block"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(Text(verbatim: asking.map { String(localized: "Ask \(holder) to unblock \($0.name)?") } ?? ""),
                                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible,
                                presenting: asking) { site in
                // The title above says who: iOS draws this button, and a long name breaks it.
                Button("Ask") { Task { await state.askToUnblockWebsite(site) } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .nightSheet()
    }

    @ViewBuilder
    private var lockedContent: some View {
        WebsiteSearch(chosen: screenTime.websites,
                      fixed: Set(screenTime.websites.map(\.id)),
                      placeholder: String(localized: "Block another website"),
                      add: { site in Task { await state.blockWebsite(site) } },
                      remove: { _ in })
        if !screenTime.websites.isEmpty {
            SectionLabel(String(localized: "Blocked now"))
                .padding(.top, 22)
                .padding(.bottom, 8)
            WebsiteList(sites: screenTime.websites) { site in
                if waiting.contains(site.id) {
                    NameLabel(String(localized: "Waiting for \(holder)"), short: String(localized: "Waiting"))
                        .font(Theme.small)
                        .foregroundStyle(Theme.allowance)
                } else {
                    Button { asking = site } label: {
                        HStack(spacing: 3) {
                            NameLabel(String(localized: "Ask \(holder)"), short: String(localized: "Ask"))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TextActionStyle(color: Theme.muted, size: 13))
                    .disabled(state.busy)
                }
            }
        }
        Text("Adding a website blocks it right away. Unblocking one asks \(holder), like unblocking an app.")
            .font(Theme.small)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
            .padding(.horizontal, 4)
    }

    private var waitingBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Theme.allowance).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("Waiting for \(holder)")
                    .font(Theme.sans(14, .semibold))
                Text("You asked to unblock \(AppChange.websites(waiting.count)).")
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button("Withdraw") { Task { await state.withdrawAppChange() } }
                .buttonStyle(TextActionStyle(weight: .semibold))
                .disabled(state.busy)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.panel))
    }
}
