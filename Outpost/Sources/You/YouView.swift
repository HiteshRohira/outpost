import SwiftUI
import Charts

struct YouView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var confirmReset = false
    @State private var showLegend = false
    @State private var showSkillMap = false
    @State private var username = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ratingHeader
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                }

                Section {
                    DisclosureGroup(isExpanded: $showSkillMap) {
                        ForEach(Curriculum.stages) { stage in
                            let units = Curriculum.units.filter { $0.stage == stage.id && !$0.isRulesUnit }
                            if !units.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(stage.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    ForEach(units) { u in SkillRow(unit: u) }
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    } label: {
                        let skills = Curriculum.units.filter { !$0.isRulesUnit }
                        let solid = skills.filter { store.progress($0).level >= 3 }.count
                        HStack {
                            Text("All skills")
                            Spacer()
                            Text("\(solid) of \(skills.count) solid")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup("What the levels mean", isExpanded: $showLegend) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(1...5, id: \.self) { l in
                                HStack(alignment: .top, spacing: 10) {
                                    LevelDots(level: l, size: 6).frame(width: 52, alignment: .leading).padding(.top, 5)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(Curriculum.levelNames[l]).font(.subheadline.weight(.semibold))
                                        Text(Curriculum.levelDescriptions[l]).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("Skill map")
                }

                Section {
                    HStack {
                        ChessComUsernameField(text: $username, boxed: false, onSubmit: saveUsername)
                        if username != store.state.settings.username {
                            Button("Save", action: saveUsername).font(.subheadline.bold())
                                .disabled(!username.isEmpty && ChessComProfile.username(from: username) == nil)
                        }
                    }
                    ChessComHelp().padding(.vertical, 2)
                } header: {
                    Text("chess.com")
                }

                Section {
                    Toggle("Turn my games into practice", isOn: Binding(get: { store.state.settings.autoPractice }, set: { on in
                        store.state.settings.autoPractice = on
                        // Start over with the right games, or stop.
                        if games.batchIsQuiet { games.cancelBatchAnalysis() }
                        AutoPractice.run(store: store, games: games)
                    }))
                } header: {
                    Text("Games")
                } footer: {
                    Text("Analyzes your new games on this phone and adds your biggest mistakes to the Daily mix. Pauses in Low Power Mode.")
                }

                Section("Settings") {
                    NavigationLink {
                        AppearanceView()
                    } label: {
                        AppearanceRowLabel()
                    }
                    NavigationLink {
                        AnalysisSettingsView()
                    } label: {
                        HStack {
                            Text("Analysis")
                            Spacer()
                            Text("\(store.state.settings.analysisLevel.title) · Depth \(store.state.settings.analysisLevel.depth)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Board coordinates", isOn: Binding(get: { store.state.settings.showCoordinates },
                                                              set: { store.state.settings.showCoordinates = $0 }))
                    Toggle("Haptics", isOn: Binding(get: { store.state.settings.haptics }, set: { store.setHaptics($0) }))
                    Toggle("Sounds", isOn: Binding(get: { store.state.settings.sounds }, set: { store.setSounds($0) }))
                    Button("Reset progress", role: .destructive) { confirmReset = true }
                        .confirmationDialog("Reset all progress?", isPresented: $confirmReset, titleVisibility: .visible) {
                            Button("Reset", role: .destructive) {
                                Haptics.warning()
                                store.resetProgress()
                            }
                        } message: {
                            Text("Levels, ratings and reviews will be cleared.")
                        }
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Outpost \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        Text("Puzzles and opening data from Lichess (CC0). Analysis by Stockfish (GPL). Sparring by Maia-2 (MIT, CSSLab).")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("You")
            .onAppear { username = store.state.settings.username }
            .onChange(of: store.state.settings.username) { _, u in username = u }
        }
    }

    private func saveUsername() {
        let raw = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = ChessComProfile.username(from: raw) ?? raw
        guard u.isEmpty || ChessComProfile.isValidName(u) else { return }
        store.state.settings.username = u
        username = store.state.settings.username
        Haptics.success()
    }

    private var ratingHeader: some View {
        let history = store.state.ratingHistory
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Puzzle rating").font(.subheadline).foregroundStyle(.secondary)
                    Text("\(Int(store.state.rating.rounded()))")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Label("\(store.streak)", systemImage: "flame.fill").foregroundStyle(.orange).font(.headline)
                    Text("day streak").font(.caption).foregroundStyle(.secondary)
                }
            }
            if history.count >= 3 {
                Chart(Array(history.suffix(120).enumerated()), id: \.offset) { i, p in
                    LineMark(x: .value("n", i), y: .value("Rating", p.rating))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Theme.accent)
                    AreaMark(x: .value("n", i), yStart: .value("min", minY(history)), yEnd: .value("Rating", p.rating))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: minY(history)...maxY(history))
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .frame(height: 90)
            }
        }
    }

    private func minY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).min() ?? 0) - 20 }
    private func maxY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).max() ?? 100) + 20 }
}

struct SkillRow: View {
    let unit: Unit
    @EnvironmentObject private var store: Store

    var body: some View {
        let up = store.progress(unit)
        let unlocked = store.isUnlocked(unit)
        HStack(spacing: 12) {
            Image(systemName: unlocked ? unit.symbol : "lock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(unlocked ? Theme.accent : .secondary)
                .frame(width: 22)
            Text(unit.title)
                .font(.subheadline)
                .foregroundStyle(unlocked ? .primary : .secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if up.weakSpot {
                Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
            }
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(i <= up.level ? Theme.levelColor(up.level) : Color(.tertiarySystemFill))
                        .frame(width: 16, height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Level \(up.level) of 5")
        }
    }
}

/// Settings row: "Board & pieces" with the current set on the current board.
struct AppearanceRowLabel: View {
    @ObservedObject private var appearance = Appearance.shared
    var body: some View {
        HStack {
            Text("Board & pieces")
            Spacer()
            HStack(spacing: 0) {
                ZStack { appearance.board.lightColor; appearance.image("wN").resizable().interpolation(.high) }
                ZStack { appearance.board.darkColor; appearance.image("bQ").resizable().interpolation(.high) }
            }
            .frame(width: 52, height: 26)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
        }
    }
}
