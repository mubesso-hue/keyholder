import SwiftUI

/// Give someone you're tied to a name only you see.
///
/// A sheet with its own text state. It used to be an alert with a text field
/// bound to state in the modifier; from Settings that sent an empty name,
/// which the server reads as "clear the nickname", so renaming did nothing.
struct RenameSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    let profile: Profile
    @State private var text: String

    init(profile: Profile) {
        self.profile = profile
        _text = State(initialValue: profile.displayName)
    }

    private var ownName: String { profile.realName ?? profile.displayName }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(ownName, text: $text)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { save() }
                } footer: {
                    Text("Only you see this name. Their own name is \(ownName).")
                }
                if profile.hasNickname {
                    Section {
                        Button("Use their own name") { finish(with: "") }
                    }
                }
            }
            .navigationTitle("Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmed.isEmpty || trimmed == profile.displayName)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    /// An empty name is never sent from here: clearing has its own button.
    private func save() {
        guard !trimmed.isEmpty, trimmed != profile.displayName else { return }
        finish(with: String(trimmed.prefix(40)))
    }

    private func finish(with name: String) {
        dismiss()
        Task { await state.rename(profile, to: name) }
    }
}

extension View {
    func renameAlert(_ target: Binding<Profile?>) -> some View {
        sheet(item: target) { profile in RenameSheet(profile: profile) }
    }
}
