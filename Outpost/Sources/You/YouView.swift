import SwiftUI
import Charts

struct YouView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var confirmReset = false
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        ratingHeader
                            .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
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
                        Text("Reads your new games on this phone and adds your biggest mistakes to the Daily mix. Pauses in Low Power Mode.")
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
                                Text("\(store.state.settings.analysisLevel.title)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Toggle("Light mode", isOn: Binding(get: { store.state.settings.lightMode },
                                                           set: { store.state.settings.lightMode = $0 }))
                        Toggle("Board coordinates", isOn: Binding(get: { store.state.settings.showCoordinates },
                                                                  set: { store.state.settings.showCoordinates = $0 }))
                        Toggle("Haptics", isOn: Binding(get: { store.state.settings.haptics }, set: { store.setHaptics($0) }))
                        Toggle("Sounds", isOn: Binding(get: { store.state.settings.sounds }, set: { store.setSounds($0) }))
                        Button("Reset progress", role: .destructive) { confirmReset = true }
                            .confirmationDialog("Reset all progress?", isPresented: $confirmReset, titleVisibility: .visible) {
                                Button("Reset", role: .destructive) {
                                    Haptics.warning()
                                    dismiss()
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
                .listRowBackground(Theme.panel)
            }
            .listStyle(.insetGrouped)
            .pageList()
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
                    Text(verbatim: "\(Int(store.state.rating.rounded()))")
                        .font(.text(.largeTitle, .semibold))
                        .contentTransition(.numericText())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(store.streak) day\(store.streak == 1 ? "" : "s")").font(.text(.headline, .semibold))
                    Text("in a row").font(.footnote).foregroundStyle(Theme.quiet)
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
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(Theme.line)
                        AxisValueLabel(format: FloatingPointFormatStyle<Double>().grouping(.never))
                    }
                }
                .frame(height: 90)
            }
        }
    }

    private func minY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).min() ?? 0) - 20 }
    private func maxY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).max() ?? 100) + 20 }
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
