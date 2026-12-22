import SwiftUI

struct GamesView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var router: Router
    @State private var path: [String] = []
    @State private var showPaste = false

    private var username: String { store.state.settings.username.trimmingCharacters(in: .whitespaces) }
    private var list: [ChessGame] { games.listedGames(username: username) }
    private var profile: CoachProfile {
        CoachInsightsEngine.build(from: list, userRating: Int(store.state.rating), removed: store.state.removedPersonal)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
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
                            .padding(.top, 20)
                        }
                    } else {
                        CoachLine(list: list, profile: profile)
                        ReadingLine()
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
            .page()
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
    }

    private func openPending() {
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

/// One sentence about your recent games, once there's enough to say something. The numbers are a tap away.
private struct CoachLine: View {
    let list: [ChessGame]
    let profile: CoachProfile

    var body: some View {
        let slips = list.lazy.filter { $0.analysis != nil }.prefix(10).reduce(0) { $0 + ($1.analysis?.keyMoments.count ?? 0) }
        if slips >= 3, let weakest = profile.weakestPhase {
            VStack(alignment: .leading, spacing: 10) {
                CoachBubble(text: Self.sentence(weakest))
                NavigationLink("Show the numbers", value: CoachInsightsView.routeId)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                    .padding(.leading, 15)
            }
            .padding(.bottom, 20)
        }
    }

    private static func sentence(_ phase: GamePhase) -> String {
        switch phase {
        case .opening: "Lately you lose the most ground in the opening. A few rounds with your openings will help most."
        case .middlegame: "Lately most of your slips come in the middlegame. Before each move, look at what your opponent threatens."
        case .endgame: "Lately you lose the most ground in the endgame. The endgame lessons in the Library are worth a look."
        }
    }
}

/// Shown while games are being read in the background.
private struct ReadingLine: View {
    @EnvironmentObject private var games: GamesStore
    var body: some View {
        if let b = games.batchProgress {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading your games, \(b.currentIndex) of \(b.totalCount)").font(.subheadline).foregroundStyle(Theme.quiet)
                Spacer()
                Button("Stop") { Haptics.tap(); games.cancelBatchAnalysis() }.font(.subheadline).foregroundStyle(Theme.accent)
            }
            .padding(.bottom, 14)
        }
    }
}

// MARK: - Rows

/// What the game was about comes first. The result is a letter, the rest is small print.
private struct GameRow: View {
    let game: ChessGame
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(game.result.letter)
                .font(.number(.headline, .semibold))
                .foregroundStyle(game.result.color)
                .frame(minWidth: 18)
                .accessibilityLabel(game.result.word)
            VStack(alignment: .leading, spacing: 4) {
                Text(hasStory ? GameHeadline.sentence(game) : title)
                    .font(.text(.body, .medium))
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 6) {
                    SideDot(color: game.userColor, size: 10)
                    Text(detail).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if game.source == .sparring { return "Free game" }
        return "Against \(game.opponent.username)"
    }

    /// A game without a slip has nothing to tell, so it goes by its opponent.
    private var hasStory: Bool { game.analysis?.keyMoments.isEmpty == false }

    private var detail: String {
        let who = !hasStory ? "" : game.source == .sparring ? "Free game" : game.opponent.username
        let person = [who, game.opponent.rating.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return [game.analysis != nil && !hasStory ? "No big mistakes" : "", person, game.timeClassLabel, game.endTime.formatted(.relative(presentation: .named))]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private struct ErrorCard: View {
    let text: String
    var onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(Theme.warning)
            Text(text).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .panel(padding: 12)
        .padding(.bottom, 16)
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
            Text("Bring in your chess.com games").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
            HStack(spacing: 8) {
                ChessComUsernameField(text: $name, onSubmit: save)
                    .focused($focused)
                Button("Save", action: save)
                    .buttonStyle(SmallButtonStyle(filled: true))
                    .disabled(ChessComProfile.username(from: name) == nil)
            }
            ChessComHelp()
        }
        .padding(.bottom, 20)
        .overlay(alignment: .bottom) { Hairline() }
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
                        .font(.move(.callout, .regular))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .padding(8)
                    if text.isEmpty {
                        Text("Game link, PGN or profile link")
                            .font(.callout)
                            .foregroundStyle(Theme.quiet)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 120)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))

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
                    .buttonBorderShape(.roundedRectangle(radius: Theme.buttonRadius))
                    .controlSize(.large)
                    .tint(Theme.accent)

                    Button(action: submit) {
                        if working { ProgressView().tint(Theme.quiet) } else { Text("Import") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .page()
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
