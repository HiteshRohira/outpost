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
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ratingHeader
                    chessCom
                    gamesSection
                    settings
                    about
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .page()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { username = store.state.settings.username }
            .onChange(of: store.state.settings.username) { _, u in username = u }
        }
    }

    private var chessCom: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "chess.com")
            HStack(alignment: .top, spacing: 8) {
                ChessComUsernameField(text: $username, onSubmit: saveUsername)
                if username != store.state.settings.username {
                    Button("Save", action: saveUsername)
                        .buttonStyle(SmallButtonStyle(filled: true))
                        .disabled(!username.isEmpty && ChessComProfile.username(from: username) == nil)
                        .frame(minHeight: 53)
                }
            }
            ChessComHelp()
        }
    }

    private var gamesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Games")
            Toggle("Turn my games into practice", isOn: Binding(get: { store.state.settings.autoPractice }, set: { on in
                store.state.settings.autoPractice = on
                // Start over with the right games, or stop.
                if games.batchIsQuiet { games.cancelBatchAnalysis() }
                AutoPractice.run(store: store, games: games)
            }))
            .switchRow()
            Text("Reads your new games on this phone and adds your biggest mistakes to the Daily mix. Pauses in Low Power Mode.")
                .settingNote()
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Settings")
            Toggle("Light mode", isOn: $store.state.settings.lightMode)
                .switchRow()
            NavigationLink {
                AppearanceView()
            } label: {
                SettingLink(title: "Board & pieces") { AppearanceThumbnail() }
            }
            .buttonStyle(PressableStyle())
            Toggle("Board coordinates", isOn: $store.state.settings.showCoordinates)
                .switchRow()
            NavigationLink {
                AnalysisSettingsView()
            } label: {
                SettingLink(title: "Analysis") {
                    Text(store.state.settings.analysisLevel.title).font(.subheadline).foregroundStyle(Theme.quiet)
                }
            }
            .buttonStyle(PressableStyle())
            Toggle("Haptics", isOn: Binding(get: { store.state.settings.haptics }, set: { store.setHaptics($0) }))
                .switchRow()
            Toggle("Sounds", isOn: Binding(get: { store.state.settings.sounds }, set: { store.setSounds($0) }))
                .switchRow()
            Button(role: .destructive) { confirmReset = true } label: {
                Text("Reset progress")
                    .foregroundStyle(Theme.failure)
                    .settingRow()
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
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
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Outpost \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .foregroundStyle(Theme.ink)
            Text("Puzzles and opening data from Lichess (CC0). Analysis by Stockfish (GPL). Sparring by Maia-2 (MIT, CSSLab).")
                .foregroundStyle(Theme.quiet)
        }
        .font(.footnote)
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
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Puzzle rating").font(.subheadline).foregroundStyle(Theme.quiet)
                    Text(verbatim: "\(Int(store.state.rating.rounded()))")
                        .font(.number(.largeTitle, .semibold))
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.numericText())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(store.streak) day\(store.streak == 1 ? "" : "s")").font(.number(.headline, .semibold)).foregroundStyle(Theme.ink)
                    Text("in a row").font(.footnote).foregroundStyle(Theme.quiet)
                }
            }
            if history.count >= 3 {
                Chart(Array(history.suffix(120).enumerated()), id: \.offset) { i, p in
                    LineMark(x: .value("n", i), y: .value("Rating", p.rating))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Theme.accent)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: minY(history)...maxY(history))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(Theme.line)
                        AxisValueLabel(format: FloatingPointFormatStyle<Double>().grouping(.never))
                            .font(.number(.caption2))
                            .foregroundStyle(Theme.quiet)
                    }
                }
                .frame(height: 96)
            }
        }
    }

    private func minY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).min() ?? 0) - 20 }
    private func maxY(_ h: [RatingPoint]) -> Double { (h.suffix(120).map(\.rating).max() ?? 100) + 20 }
}

/// A settings line that opens another page.
private struct SettingLink<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            trailing()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.quiet)
                .accessibilityHidden(true)
        }
        .settingRow()
        .contentShape(Rectangle())
    }
}

/// The current pieces on the current board.
private struct AppearanceThumbnail: View {
    @ObservedObject private var appearance = Appearance.shared
    var body: some View {
        HStack(spacing: 0) {
            ZStack { appearance.board.lightColor; appearance.image("wN").resizable().interpolation(.high) }
            ZStack { appearance.board.darkColor; appearance.image("bQ").resizable().interpolation(.high) }
        }
        .frame(width: 56, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }
}

extension View {
    /// A line of settings. The same height with a switch, a picture or only words in it.
    func settingRow() -> some View { frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).row() }
    /// The system draws a switch 2 points wider than it says it is.
    func switchRow() -> some View { padding(.trailing, 2).settingRow() }
    /// Explains the lines above it.
    func settingNote() -> some View {
        font(.footnote)
            .foregroundStyle(Theme.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}
