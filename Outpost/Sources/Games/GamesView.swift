import SwiftUI

struct GamesView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var router: Router
    @State private var path: [String] = []
    @State private var showPaste = false

    private var username: String { store.state.settings.username.trimmingCharacters(in: .whitespaces) }
    private var list: [ChessGame] { games.visibleGames(username: username) }
    private var profile: CoachProfile {
        CoachInsightsEngine.build(from: list, userRating: Int(store.state.rating), removed: store.state.removedPersonal)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    if username.isEmpty {
                        UsernameCard()
                    }
                    if let err = games.lastError {
                        ErrorCard(text: err) { games.lastError = nil }
                    }
                    if list.isEmpty {
                        if !username.isEmpty {
                            if games.isRefreshing {
                                ProgressView().padding(.top, 60)
                            } else {
                                EmptyStateView(symbol: "rectangle.stack", title: "No games yet",
                                               message: "Play on chess.com, or paste a game.",
                                               actionTitle: "Paste a game") { showPaste = true }
                                    .padding(.top, 30)
                            }
                        } else {
                            Button { showPaste = true } label: {
                                Label("Paste a link or PGN", systemImage: "doc.on.clipboard")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        let p = profile
                        if p.analyzedCount > 0 {
                            NavigationLink(value: CoachInsightsView.routeId) { CoachSummaryCard(profile: p) }
                                .buttonStyle(PressableStyle())
                                .transition(.opacity)
                        }
                        BatchAnalyzeCard(list: list, hasInsights: p.analyzedCount > 0)
                        ForEach(list) { g in
                            NavigationLink(value: g.id) { GameRow(game: g) }
                                .buttonStyle(PressableStyle())
                                .contextMenu {
                                    if let u = g.url, let url = URL(string: u) {
                                        Link(destination: url) { Label("Open on chess.com", systemImage: "safari") }
                                    }
                                    Button(role: .destructive) { games.delete(g.id) } label: {
                                        Label("Remove", systemImage: "trash")
                                    }
                                }
                                .transition(.opacity)
                        }
                    }
                }
                // Fill the width even when only the spinner shows, or the background shrinks to a strip.
                .frame(maxWidth: .infinity)
                .padding(16)
                .animation(.smooth(duration: 0.3), value: list.map(\.id))
            }
            .background(Color(.systemGroupedBackground))
            .refreshable { await games.refresh(username: username) }
            .navigationTitle("Games")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showPaste = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Import a game")
                }
            }
            .navigationDestination(for: String.self) { id in
                if id == CoachInsightsView.routeId {
                    CoachInsightsView()
                } else {
                    GameReviewView(gameId: id).id(id)
                }
            }
            .sheet(isPresented: $showPaste) {
                PasteImportSheet { id in
                    showPaste = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { path = [id] }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        // Re-runs when the username changes (e.g. in You); throttled per user.
        .task(id: username) { await games.refreshIfStale(username: username) }
        .onAppear(perform: openPending)
        .onChange(of: router.openGameId) { _, _ in openPending() }
        .onChange(of: router.openCoachInsights) { _, _ in openPending() }
    }

    private func openPending() {
        if router.openCoachInsights {
            router.openCoachInsights = false
            path = [CoachInsightsView.routeId]
            return
        }
        guard let id = router.openGameId else { return }
        router.openGameId = nil
        guard games.game(id) != nil else {
            Log.nav.error("Asked to open \(id, privacy: .public) but it isn't in the store")
            return
        }
        Log.nav.info("Opening review \(id, privacy: .public) (stack had \(path.count))")
        path = [id]
    }
}

// MARK: - Rows

private struct GameRow: View {
    let game: ChessGame

    var body: some View {
        HStack(spacing: 14) {
            Text(game.result.letter)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(game.result.color, in: Circle())
                .accessibilityLabel(game.result.word)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(game.opponent.username)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let r = game.opponent.rating {
                        Text(verbatim: "\(r)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: game.timeClassSymbol).font(.caption2)
                    Text("\(game.timeClassLabel) · \(game.endTime.formatted(.relative(presentation: .named)))")
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let acc = game.userAccuracy {
                VStack(spacing: 0) {
                    Text("\(Int(acc.rounded()))")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                    Text("acc").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
        .contentShape(Rectangle())
    }
}

private struct ErrorCard: View {
    let text: String
    var onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(Theme.warning)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .accessibilityLabel("Dismiss")
        }
        .card()
    }
}

/// Inline username entry shown when none is set.
private struct UsernameCard: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                Text("Import your chess.com games").font(.headline)
            }
            HStack(spacing: 8) {
                ChessComUsernameField(text: $name, onSubmit: save)
                    .focused($focused)
                Button("Save", action: save)
                    .font(.subheadline.bold())
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(ChessComProfile.username(from: name) == nil)
            }
            ChessComHelp()
        }
        .card()
    }

    private func save() {
        guard let u = ChessComProfile.username(from: name) else { return }
        focused = false
        Haptics.success()
        store.state.settings.username = u
        // GamesView refetches via .task(id: username).
    }
}

// MARK: - Paste import

struct PasteImportSheet: View {
    var onImported: (String) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var working = false
    @State private var error: String?
    @State private var importTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .focused($focused)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(8)
                    if text.isEmpty {
                        Text("Game link, PGN or profile link")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 120)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.failure)
                        .transition(.opacity)
                }

                HStack(spacing: 10) {
                    // System Paste button: no "Allow Paste" prompt.
                    PasteButton(payloadType: String.self) { strings in
                        guard let s = strings.first else { return }
                        Task { @MainActor in text = s; error = nil }
                    }
                    .buttonBorderShape(.capsule)
                    .tint(Theme.accent)

                    Button(action: submit) {
                        if working { ProgressView().tint(.white) } else { Text("Import") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Import a game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { importTask?.cancel(); dismiss() }
                }
            }
            .animation(.smooth(duration: 0.2), value: error)
        }
        .onDisappear { importTask?.cancel() }
    }

    private func submit() {
        focused = false
        // A profile link sets the username instead of importing a game.
        if let u = ChessComProfile.username(inLinksOf: text) {
            store.state.settings.username = u
            Haptics.success()
            dismiss()
            return
        }
        working = true
        error = nil
        importTask?.cancel()
        importTask = Task {
            // A short share link (link.chess.com/…) may be a profile rather than a game.
            if !ChessComProfile.unresolvedLinks(in: text).isEmpty, let u = await ChessComProfile.resolve(text) {
                guard !Task.isCancelled else { return }
                store.state.settings.username = u
                Haptics.success()
                working = false
                dismiss()
                return
            }
            do {
                let g = try await games.importText(text, username: store.state.settings.username)
                // The sheet was cancelled meanwhile: don't push a review.
                guard !Task.isCancelled else { return }
                Haptics.success()
                working = false
                onImported(g.id)
            } catch {
                guard !Task.isCancelled else { return }
                Haptics.failure()
                working = false
                self.error = error.localizedDescription
            }
        }
    }
}
