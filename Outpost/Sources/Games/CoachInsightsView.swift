import SwiftUI

// MARK: - Sessions launched from coaching

/// A practice session started from Coach Insights, the Games card or Train.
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

    /// Personal key moments are saved to Train so they also come back in spaced review.
    static func mistakesSession(profile: CoachProfile, store: Store) -> CoachSession? {
        let picked = Array(profile.mistakePuzzles.filter { !store.state.removedPersonal.contains($0.id) }.prefix(10))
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
        CoachInsightsEngine.build(from: games.visibleGames(username: username), userRating: Int(store.state.rating))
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
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Coach Insights")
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
                        .font(.subheadline.bold())
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(spot.tint)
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
                Image(systemName: rec.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(rec.tint)
                    .frame(width: 44, height: 44)
                    .background(rec.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Next for you")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(rec.title).font(.title3.bold())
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
                    .font(.subheadline.bold())
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(report.earlyErrors > 0 ? Theme.warning : Theme.accent)
                    .accessibilityHint("Rehearse positions from your \(report.name) games")
            }
        }
    }
}

// MARK: - Games tab cards

/// Compact summary at the top of Games; taps through to `CoachInsightsView`.
struct CoachSummaryCard: View {
    let profile: CoachProfile

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Coach Insights").font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .card()
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts: [String] = []
        if let w = profile.weakestPhase,
           let s = profile.phases.first(where: { $0.phase == w }),
           profile.phases.filter({ $0.moveCount > 0 }).count > 1 {
            parts.append("Focus: \(w.title) (\(Int(s.averageAccuracy.rounded()))%)")
        }
        if let spot = profile.blindSpots.first {
            parts.append(spot.title)
        } else if let top = profile.allOpenings.first {
            parts.append(top.name)
        }
        if parts.isEmpty {
            return "\(profile.analyzedCount) analyzed game\(profile.analyzedCount == 1 ? "" : "s")"
        }
        return parts.joined(separator: " · ")
    }
}

/// "Analyze recent games" with live progress, estimated time and Cancel.
struct BatchAnalyzeCard: View {
    let list: [ChessGame]
    let hasInsights: Bool

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore

    static let maxCount = 5

    private var pending: [ChessGame] {
        // Lazy, so only the first few games are parsed, not the whole list.
        Array(list.lazy.filter { $0.analysis == nil && ($0.parsed?.moves.count ?? 0) >= 2 }.prefix(Self.maxCount))
    }

    var body: some View {
        Group {
            if let b = games.batchProgress {
                running(b)
            } else if !pending.isEmpty {
                idle
            }
        }
        .animation(.smooth(duration: 0.3), value: games.batchProgress == nil)
    }

    private var idle: some View {
        let level = store.state.settings.analysisLevel
        let bench = store.state.settings.benchmarkMsPerMove
        let items = pending
        let estimate = items.reduce(0.0) {
            $0 + level.estimatedSeconds(plies: $1.parsed?.moves.count ?? 80, benchmarkMsPerMove: bench)
        }
        return RowCard(symbol: "sparkles", title: hasInsights ? "Analyze recent games" : "Build your coach profile",
                       subtitle: "\(items.count) game\(items.count == 1 ? "" : "s") · \(AnalysisLevel.formatDuration(estimate))") {
            Button("Analyze") {
                Haptics.tap()
                games.startBatchAnalysis(from: list, level: level, benchmarkMsPerMove: bench, maxCount: Self.maxCount)
            }
            .font(.subheadline.bold())
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Theme.accent)
        }
        .transition(.opacity)
    }

    private func running(_ b: GamesStore.BatchProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Game \(b.currentIndex) of \(b.totalCount)", systemImage: "cpu")
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.numericText())
                Spacer()
                if let rem = b.estimatedRemainingSeconds {
                    Text(AnalysisLevel.formatRemaining(rem))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Button {
                    Haptics.tap()
                    games.cancelBatchAnalysis()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel analysis")
            }
            ProgressView(value: b.overallProgress)
                .tint(Theme.accent)
                .animation(.smooth(duration: 0.25), value: b.overallProgress)
            Text("vs \(b.currentOpponent)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .card()
        .transition(.opacity)
    }
}

// MARK: - Train row

/// "From your games: Focus" row for Train; starts the top recommendation in one tap.
struct CoachFocusRow: View {
    let profile: CoachProfile
    var start: (CoachRecommendation) -> Void
    var openInsights: () -> Void

    var body: some View {
        if let rec = profile.topRecommendation {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionHeader(title: "Focus from your games")
                    Button("Insights", action: openInsights)
                        .font(.caption.weight(.semibold))
                        .tint(Theme.accent)
                        .padding(.trailing, 4)
                }
                Button { start(rec) } label: {
                    RowCard(symbol: rec.symbol, tint: rec.tint, title: rec.title, subtitle: rec.subtitle) {
                        Text(rec.cta)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(rec.tint, in: Capsule())
                    }
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}
