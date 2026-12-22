import SwiftUI

/// Username entry that also accepts a chess.com profile link: typed, pasted
/// (system Paste button, no permission prompt) or shared into the app.
struct ChessComUsernameField: View {
    @Binding var text: String
    var boxed = true
    var onSubmit: () -> Void = {}

    @State private var resolving = false
    @State private var problem: String?
    @State private var resolveTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "at").foregroundStyle(.secondary)
                TextField("Username or profile link", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .submitLabel(.done)
                    .onSubmit {
                        if let u = ChessComProfile.username(from: text), u != text { text = u }
                        onSubmit()
                    }
                if resolving {
                    ProgressView().controlSize(.small)
                } else {
                    PasteButton(payloadType: String.self) { strings in
                        guard let s = strings.first else { return }
                        Task { @MainActor in text = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.accent)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, boxed ? 12 : 0)
            .padding(.vertical, boxed ? 8 : 0)
            .background {
                if boxed {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill))
                }
            }
            if let problem = problem ?? nameProblem {
                Text(problem).font(.caption).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Only for pastes / shares (a jump of several characters), not while typing.
        .onChange(of: text) { old, new in
            if new.count - old.count > 1 { normalize(new) } else if problem != nil { problem = nil }
        }
        .onDisappear { resolveTask?.cancel() }
    }

    /// Why a typed name can't be used. Waits for a few characters, and leaves links to `normalize`.
    private var nameProblem: String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolving, t.count >= 3, !t.contains("/"), ChessComProfile.username(from: t) == nil else { return nil }
        return "Use 3–25 letters, numbers, - or _. No spaces."
    }

    /// Turns a pasted/typed link into the bare username.
    private func normalize(_ value: String) {
        problem = nil
        resolveTask?.cancel()
        resolving = false
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/") || trimmed.contains(" ") || trimmed.hasPrefix("@") else { return }
        if let u = ChessComProfile.username(inLinksOf: trimmed) ?? (trimmed.hasPrefix("@") ? ChessComProfile.username(from: trimmed) : nil) {
            if u != value { text = u; Haptics.tap() }
            return
        }
        guard !ChessComProfile.unresolvedLinks(in: trimmed).isEmpty else {
            if trimmed.lowercased().contains("chess.com") {
                problem = "That's not a profile link. Open your profile and share or copy its link."
            }
            return
        }
        resolving = true
        resolveTask = Task { @MainActor in
            let u = await ChessComProfile.resolve(trimmed)
            defer { if !Task.isCancelled { resolving = false } }
            guard !Task.isCancelled, text == value else { return }
            if let u { text = u; Haptics.tap() } else { problem = "Couldn't read that link. Type your username instead." }
        }
    }
}

/// "Open chess.com" plus a one-line hint about sharing the profile.
struct ChessComHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Link(destination: ChessComProfile.openURL) {
                Label("Open chess.com", systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(Theme.accent)
            Text("Share your chess.com profile to Outpost, or copy its link and paste it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
