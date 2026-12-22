import SwiftUI

// MARK: - Sessions launched from coaching

/// A practice session started from the numbers page.
enum CoachSession: Identifiable {
    case puzzles([MixItem], title: String)
    case learn(LearnFlow)

    var id: String {
        switch self {
        case .puzzles(let items, let title): "puzzles-\(title)-\(items.first?.puzzle.id ?? "")"
        case .learn(let f): "learn-\(f.id)"
        }
    }
}

@MainActor
enum CoachLauncher {
    static func session(for action: CoachRecommendationAction, profile: CoachProfile, store: Store) -> CoachSession? {
        switch action {
        case .openingPractice(let report):
            return openingSession(report)
        case .learnUnit(let id):
            return learnSession(unitId: id, store: store)
        case .personalPuzzles:
            return mistakesSession(profile: profile, store: store)
        }
    }

    static func openingSession(_ report: OpeningReport) -> CoachSession? {
        let items = report.practicePuzzles.map { MixItem(puzzle: $0, context: .openingPractice(report.name)) }
        return items.isEmpty ? nil : .puzzles(items, title: report.name)
    }

    static func learnSession(unitId: String, store: Store) -> CoachSession? {
        guard let unit = Curriculum.unit(unitId) else { return nil }
        return .learn(store.progress(unit).lessonDone ? .practice(unit) : .lesson(unit))
    }

    /// Personal key moments are saved so they also come back in spaced review.
    static func mistakesSession(profile: CoachProfile, store: Store) -> CoachSession? {
        let picked = Array(profile.mistakePuzzles.prefix(10))
        guard !picked.isEmpty else { return nil }
        for p in picked.reversed() where !store.hasPersonal(p.id) {
            if let gameId = gameId(fromPersonalId: p.id) { store.addPersonal(p, gameId: gameId) }
        }
        return .puzzles(picked.map { MixItem(puzzle: $0, context: .personal) }, title: "Your mistakes")
    }

    /// Personal puzzle ids are `game-<gameId>-<ply>`.
    private static func gameId(fromPersonalId id: String) -> String? {
        guard id.hasPrefix("game-"), let dash = id.lastIndex(of: "-") else { return nil }
        let start = id.index(id.startIndex, offsetBy: 5)
        guard start < dash else { return nil }
        return String(id[start..<dash])
    }
}

/// Full-screen presenter for a `CoachSession`.
struct CoachSessionView: View {
    let session: CoachSession
    var onChange: (CoachSession?) -> Void

    var body: some View {
        switch session {
        case .puzzles(let items, let title):
            PuzzleSessionView(source: .list(items, title: title)) { onChange(nil) }
        case .learn(let flow):
            LearnFlowView(flow: flow, onClose: { onChange(nil) }, onChange: { onChange($0.map(CoachSession.learn)) })
        }
    }
}

// MARK: - Coach Insights screen

struct CoachInsightsView: View {
    static let routeId = "coach-insights"

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var session: CoachSession?
    @State private var openingSide: PieceColor = .white
    @State private var showAllOpenings = false
    @State private var didPickSide = false

    private var username: String { store.state.settings.username.trimmingCharacters(in: .whitespaces) }
    private var profile: CoachProfile {
        CoachInsightsEngine.build(from: games.visibleGames(username: username), userRating: Int(store.state.rating), removed: store.state.removedPersonal)
    }

    var body: some View {
        let p = profile
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if p.analyzedCount == 0 {
                    EmptyStateView(symbol: "chart.bar.doc.horizontal", title: "No insights yet",
                                   message: "Analyze a few games and your coach profile builds itself.")
                        .card()
                } else {
                    if let rec = p.topRecommendation {
                        RecommendationCard(rec: rec) { launch(rec.action, profile: p) }
                    }
                    phaseSection(p)
                    openingsSection(p)
                    focusSection(p)
                    Text("Based on \(p.analyzedCount) analyzed game\(p.analyzedCount == 1 ? "" : "s")")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
            .animation(.smooth(duration: 0.3), value: openingSide)
            .animation(.smooth(duration: 0.3), value: showAllOpenings)
        }
        .paper()
        .navigationTitle("Your numbers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Open on the side with more games.
            guard !didPickSide else { return }
            didPickSide = true
            let p = profile
            let w = p.whiteOpenings.reduce(0) { $0 + $1.gamesCount }
            let b = p.blackOpenings.reduce(0) { $0 + $1.gamesCount }
            openingSide = b > w ? .black : .white
        }
        .fullScreenCover(item: $session) { s in
            CoachSessionView(session: s) { next in
                session = nil
                if let next {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { session = next }
                }
            }
            .environmentObject(store)
        }
    }

    private func launch(_ action: CoachRecommendationAction, profile p: CoachProfile) {
        guard let s = CoachLauncher.session(for: action, profile: p, store: store) else { return }
        Haptics.tap()
        session = s
    }

    // MARK: Phases

    private func phaseSection(_ p: CoachProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "By phase")
            VStack(alignment: .leading, spacing: 16) {
                ForEach(p.phases) { s in
                    PhaseBar(summary: s, isWeakest: s.phase == p.weakestPhase && p.phases.filter { $0.moveCount > 0 }.count > 1)
                }
                if !p.weakestTakeaway.isEmpty {
                    Divider()
                    Text(p.weakestTakeaway)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .card()
        }
    }

    // MARK: Openings

    @ViewBuilder
    private func openingsSection(_ p: CoachProfile) -> some View {
        let all = openingSide == .white ? p.whiteOpenings : p.blackOpenings
        if !p.whiteOpenings.isEmpty || !p.blackOpenings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Your openings")
                Picker("Side", selection: $openingSide) {
                    Text("As White").tag(PieceColor.white)
                    Text("As Black").tag(PieceColor.black)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: openingSide)

                if all.isEmpty {
                    Text("No analyzed games as \(openingSide == .white ? "White" : "Black") yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                } else {
                    let shown = showAllOpenings ? all : Array(all.prefix(4))
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, report in
                            if i > 0 { Divider().padding(.leading, 4) }
                            OpeningRow(report: report) {
                                if let s = CoachLauncher.openingSession(report) {
                                    Haptics.tap()
                                    session = s
                                }
                            }
                            .padding(.vertical, 10)
                        }
                    }
                    .card()
                    if all.count > 4 {
                        Button(showAllOpenings ? "Show less" : "Show all \(all.count)") {
                            showAllOpenings.toggle()
                        }
                        .font(.subheadline.weight(.semibold))
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    // MARK: Focus

    @ViewBuilder
    private func focusSection(_ p: CoachProfile) -> some View {
        if !p.blindSpots.isEmpty || !p.mistakePuzzles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Focus")
                ForEach(p.blindSpots) { spot in
                    RowCard(symbol: spot.symbol, tint: spot.tint, title: spot.title, subtitle: spot.detail) {
                        Button(spot.openingToPractice != nil ? "Practice" : "Train") {
                            if let o = spot.openingToPractice {
                                launch(.openingPractice(o), profile: p)
                            } else if let u = spot.recommendedUnitId {
                                launch(.learnUnit(u), profile: p)
                            }
                        }
                        .buttonStyle(SmallButtonStyle())
                    }
                }
                if !p.mistakePuzzles.isEmpty {
                    Button { launch(.personalPuzzles, profile: p) } label: {
                        RowCard(symbol: "scope", title: "Your mistakes",
                                subtitle: "\(min(10, p.mistakePuzzles.count)) position\(p.mistakePuzzles.count == 1 ? "" : "s") from your games")
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }
}

// MARK: - Pieces

private struct RecommendationCard: View {
    let rec: CoachRecommendation
    var action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Next for you")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(rec.title).font(.note(.title3, .semibold))
                    Text(rec.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button(rec.cta, action: action)
                .buttonStyle(PrimaryButtonStyle())
        }
        .card()
    }
}

private struct PhaseBar: View {
    let summary: PhaseSummary
    let isWeakest: Bool

    private var tint: Color {
        if summary.moveCount == 0 { return .secondary }
        return isWeakest ? Theme.warning : Theme.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: summary.phase.symbol)
                    .font(.subheadline)
                    .foregroundStyle(tint)
                    .frame(width: 20)
                Text(summary.phase.title).font(.subheadline.weight(.semibold))
                if isWeakest {
                    Chip(text: "Focus", color: Theme.warning)
                }
                Spacer()
                if summary.moveCount > 0 {
                    Text("\(Int(summary.averageAccuracy.rounded()))%")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                } else {
                    Text("Not reached").font(.subheadline).foregroundStyle(.tertiary)
                }
            }
            ProgressCapsule(value: summary.averageAccuracy, total: 100, color: tint)
                .accessibilityLabel("\(summary.phase.title) accuracy \(Int(summary.averageAccuracy.rounded())) percent")
            if summary.moveCount > 0 {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var errorText: String {
        var parts: [String] = []
        if summary.mistakes > 0 { parts.append("\(summary.mistakes) mistake\(summary.mistakes == 1 ? "" : "s")") }
        if summary.blunders > 0 { parts.append("\(summary.blunders) blunder\(summary.blunders == 1 ? "" : "s")") }
        let games = "\(summary.gamesReached) game\(summary.gamesReached == 1 ? "" : "s")"
        return parts.isEmpty ? "Clean · \(games)" : parts.joined(separator: " · ") + " · \(games)"
    }
}

private struct OpeningRow: View {
    let report: OpeningReport
    var practice: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(report.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("\(report.gamesCount) game\(report.gamesCount == 1 ? "" : "s")")
                    Text("·")
                    Text("\(report.wins)–\(report.draws)–\(report.losses)")
                        .monospacedDigit()
                        .accessibilityLabel("\(report.wins) wins, \(report.draws) draws, \(report.losses) losses")
                    if report.openingAccuracy > 0 {
                        Text("·")
                        Text("\(Int(report.openingAccuracy.rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(report.earlyErrors > 0 ? Theme.warning : .secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !report.practicePuzzles.isEmpty {
                Button("Practice", action: practice)
                    .buttonStyle(SmallButtonStyle())
                    .accessibilityHint("Rehearse positions from your \(report.name) games")
            }
        }
    }
}
