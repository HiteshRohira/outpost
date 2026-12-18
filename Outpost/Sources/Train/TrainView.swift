import SwiftUI

enum TrainSession: Identifiable {
    case mix([MixItem])
    case weak(Unit)
    case personal([MixItem])
    case coach(CoachSession)

    var id: String {
        switch self {
        case .mix: "mix"
        case .weak(let u): "weak-\(u.id)"
        case .personal: "personal"
        case .coach(let c): "coach-\(c.id)"
        }
    }
}

struct TrainView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var games: GamesStore
    @State private var session: TrainSession?
    @State private var showSparring = false

    /// Latest chess.com rating (rapid first), used to pitch the sparring partner at the user's level.
    private var chessComRating: Int? {
        let mine = games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces))
            .filter { $0.source == .chesscom && $0.userColorKnown }
        return (mine.first { $0.timeClass == "rapid" } ?? mine.first)?.user.rating
    }

    private var coachProfile: CoachProfile {
        let username = store.state.settings.username.trimmingCharacters(in: .whitespaces)
        return CoachInsightsEngine.build(from: games.visibleGames(username: username), userRating: Int(store.state.rating))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if store.practicedUnits.isEmpty && store.dueReviews().isEmpty && store.dueCheckUnits().isEmpty {
                        EmptyStateView(symbol: "target", title: "Your daily mix starts soon",
                                       message: "Finish your first lesson and puzzles from it will show up here, mixed and spaced out.",
                                       actionTitle: "Go to Learn") { router.tab = .learn }
                            .card()
                    } else {
                        DailyMixCard { session = .mix(store.buildMix(count: max(4, 12 - store.mixDoneToday))) }
                    }

                    HStack(spacing: 10) {
                        StatTile(value: "\(Int(store.state.rating.rounded()))", label: "Puzzle rating", symbol: "chart.line.uptrend.xyaxis")
                        StatTile(value: "\(store.streak)", label: store.streak == 1 ? "Day streak" : "Day streak", symbol: "flame.fill", tint: .orange)
                        StatTile(value: "\(store.solvedToday)", label: "Today", symbol: "checkmark.circle.fill", tint: Theme.success)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Play")
                        Button {
                            Haptics.tap()
                            showSparring = true
                        } label: {
                            RowCard(symbol: "person.2.fill", title: "Sparring",
                                    subtitle: "A full game against a human-like partner at your level")
                        }
                        .buttonStyle(PressableStyle())
                    }

                    let coach = coachProfile
                    if coach.analyzedCount > 0 {
                        CoachFocusRow(profile: coach) { rec in
                            guard let s = CoachLauncher.session(for: rec.action, profile: coach, store: store) else { return }
                            Haptics.tap()
                            session = .coach(s)
                        } openInsights: {
                            router.openCoachInsights = true
                            router.tab = .games
                        }
                    }

                    let weak = store.weakUnits
                    if !weak.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Weak spots")
                            ForEach(weak) { u in
                                RowCard(symbol: u.symbol, tint: Theme.warning, title: u.title, subtitle: "Slipped on a check-up") {
                                    Button("Fix it") { session = .weak(u) }
                                        .font(.subheadline.bold())
                                        .buttonStyle(.borderedProminent)
                                        .buttonBorderShape(.capsule)
                                        .tint(Theme.warning)
                                }
                            }
                        }
                    }

                    if !store.state.personal.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "From your games")
                            Button {
                                session = .personal(personalItems())
                            } label: {
                                RowCard(symbol: "person.crop.square", title: "\(store.state.personal.count) position\(store.state.personal.count == 1 ? "" : "s") from your games",
                                        subtitle: "Find the move you missed")
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }

                    let upcoming = store.state.reviews.values.filter { $0.due > Date() }.count
                    if upcoming > 0 {
                        Label("\(upcoming) puzzle\(upcoming == 1 ? "" : "s") scheduled to come back", systemImage: "calendar.badge.clock")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Train")
            .sheet(isPresented: $showSparring) {
                SparringSetupView(suggestedRating: chessComRating) { game in
                    games.addLocalGame(game)
                    showSparring = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        router.tab = .games
                        router.openGameId = game.id
                    }
                }
                .environmentObject(store)
            }
        }
        .fullScreenCover(item: $session) { s in
            switch s {
            case .mix(let items):
                PuzzleSessionView(source: .list(items, title: "Daily mix")) { session = nil }
            case .weak(let u):
                PuzzleSessionView(source: .practice(u, count: 10)) { session = nil }
            case .personal(let items):
                PuzzleSessionView(source: .list(items, title: "From your games")) { session = nil }
            case .coach(let c):
                CoachSessionView(session: c) { next in
                    session = nil
                    if let next {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { session = .coach(next) }
                    }
                }
            }
        }
    }

    private func personalItems() -> [MixItem] {
        let now = Date()
        let sorted = store.state.personal.sorted { a, b in
            let da = store.state.reviews[a.id]?.due ?? .distantFuture
            let db = store.state.reviews[b.id]?.due ?? .distantFuture
            return (da <= now ? 0 : 1, da) < (db <= now ? 0 : 1, db)
        }
        return sorted.prefix(10).map { MixItem(puzzle: $0, context: .personal) }
    }
}

struct DailyMixCard: View {
    var start: () -> Void
    @EnvironmentObject private var store: Store

    var body: some View {
        let done = min(store.mixDoneToday, 12)
        let reviews = store.dueReviews().count
        let checks = store.dueCheckUnits().count
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color(.tertiarySystemFill), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(done) / 12)
                        .stroke(done >= 12 ? Theme.gold : Theme.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(duration: 0.6), value: done)
                    if done >= 12 {
                        Image(systemName: "checkmark").font(.title3.bold()).foregroundStyle(Theme.gold)
                    } else {
                        Text("\(done)/12").font(.caption.bold().monospacedDigit())
                    }
                }
                .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily mix").font(.title3.bold())
                    Text(subtitle(done: done, reviews: reviews, checks: checks))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            Button(done == 0 ? "Start" : (done >= 12 ? "Another round" : "Continue"), action: start)
                .buttonStyle(PrimaryButtonStyle(color: done >= 12 ? Theme.accent.opacity(0.85) : Theme.accent))
        }
        .card()
    }

    private func subtitle(done: Int, reviews: Int, checks: Int) -> String {
        if done >= 12 { return "Done for today." }
        var parts: [String] = []
        if reviews > 0 { parts.append("\(reviews) review\(reviews == 1 ? "" : "s")") }
        if checks > 0 { parts.append("\(checks) check-up\(checks == 1 ? "" : "s")") }
        return parts.isEmpty ? "Mixed puzzles from what you've learned" : parts.joined(separator: " · ") + " waiting"
    }
}
