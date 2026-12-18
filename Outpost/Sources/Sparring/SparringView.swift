import SwiftUI

// MARK: - Strength levels

/// Maia-2 knows 11 rating bands; the picker offers exactly those, so the label never overpromises.
enum SparringLevel {
    static let bands: [Int] = [1000, 1100, 1200, 1300, 1400, 1500, 1600, 1700, 1800, 1900, 2000]

    static func band(for rating: Int) -> Int {
        if rating < 1100 { return 1000 }
        if rating >= 2000 { return 2000 }
        return (rating / 100) * 100
    }

    static func label(_ band: Int) -> String {
        switch band {
        case ..<1100: "Under 1100"
        case 2000...: "2000+"
        default: "\(band)–\(band + 99)"
        }
    }

    /// Representative Elo to feed the model for a band.
    static func elo(_ band: Int) -> Int { band < 1100 ? 1000 : band + 50 }
}

enum SparringSide: String, CaseIterable, Identifiable {
    case white, random, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: "White"
        case .random: "Random"
        case .black: "Black"
        }
    }
    func resolve() -> PieceColor {
        switch self {
        case .white: .white
        case .black: .black
        case .random: Bool.random() ? .white : .black
        }
    }
}

struct SparringResult: Equatable {
    enum Kind { case win, loss, draw }
    let kind: Kind
    let reason: String

    var title: String {
        switch kind {
        case .win: "You won"
        case .loss: "You lost"
        case .draw: "Draw"
        }
    }

    /// chess.com-style result codes, so finished games read like imported ones.
    func codes(userColor: PieceColor) -> (white: String, black: String) {
        let mine: String, theirs: String
        switch kind {
        case .win: mine = "win"; theirs = reason == "Resigned" ? "resigned" : "checkmated"
        case .loss: mine = reason == "Resigned" ? "resigned" : "checkmated"; theirs = "win"
        case .draw:
            let code = reason == "Stalemate" ? "stalemate" : reason == "Repetition" ? "repetition"
                : reason == "Insufficient material" ? "insufficient" : "50move"
            mine = code; theirs = code
        }
        return userColor == .white ? (mine, theirs) : (theirs, mine)
    }
}

// MARK: - Controller

@MainActor
final class SparringController: ObservableObject {
    let board: BoardModel
    let userColor: PieceColor
    let opponentBand: Int
    let userElo: Int
    let startedAt = Date()

    @Published private(set) var thinking = false
    @Published private(set) var result: SparringResult?
    @Published private(set) var moves: [Move] = []
    @Published private(set) var engineMissing = false

    private var positions: [Position] = [.start]
    private var replyTask: Task<Void, Never>?

    init(userColor: PieceColor, opponentBand: Int, userElo: Int) {
        self.userColor = userColor
        self.opponentBand = opponentBand
        self.userElo = userElo
        board = BoardModel(position: .start, orientation: userColor)
        board.userColor = userColor
        board.onUserMove = { [weak self] m in self?.userPlayed(m) }
    }

    var position: Position { positions.last ?? .start }
    var canTakeBack: Bool { result == nil && userMoveCount > 0 }
    private var userMoveCount: Int {
        // The user's moves are at even plies as White, odd plies as Black.
        let first = userColor == .white ? 0 : 1
        return moves.count > first ? (moves.count - first + 1) / 2 : 0
    }

    func start() {
        Sounds.play(.start)
        if userColor == .black { scheduleReply() }
    }

    func stop() { replyTask?.cancel() }

    private func userPlayed(_ m: Move) {
        record(m)
        if !checkGameOver() { scheduleReply() }
    }

    private func record(_ m: Move) {
        positions.append(position.applying(m))
        moves.append(m)
    }

    private func scheduleReply() {
        board.interactive = false
        thinking = true
        let pos = position
        let elo = SparringLevel.elo(opponentBand)
        let oppo = userElo
        let ply = moves.count
        replyTask = Task { [weak self] in
            let clock = ContinuousClock()
            let started = clock.now
            let move = await MaiaEngine.shared.chooseMove(pos, moverElo: elo, opponentElo: oppo)
            // A short, human pause so replies don't land instantly. Quicker in the opening
            // and when there's only one legal move.
            let pause: Double
            if pos.legalMoves.count == 1 { pause = 0.35 }
            else if ply < 8 { pause = .random(in: 0.35...0.8) }
            else { pause = .random(in: 0.6...1.5) + (pos.isInCheck ? 0.3 : 0) }
            let elapsed = Double(started.duration(to: clock.now).components.attoseconds) / 1e18
                + Double(started.duration(to: clock.now).components.seconds)
            if pause > elapsed { try? await Task.sleep(for: .seconds(pause - elapsed)) }
            guard let self, !Task.isCancelled, self.position == pos else { return }
            self.thinking = false
            guard let move else {
                self.engineMissing = true
                return
            }
            self.board.play(move)
            self.record(move)
            if !self.checkGameOver() { self.board.interactive = true }
        }
    }

    /// Takes back the user's last move (and the reply to it, if one was played).
    func takeBack() {
        guard canTakeBack else { return }
        replyTask?.cancel()
        thinking = false
        let lastWasUser = position.turn != userColor
        let count = lastWasUser ? 1 : 2
        for _ in 0..<count {
            board.undo()
            moves.removeLast()
            positions.removeLast()
        }
        board.interactive = true
        Haptics.tap()
    }

    func resign() {
        guard result == nil else { return }
        replyTask?.cancel()
        thinking = false
        finish(SparringResult(kind: .loss, reason: "Resigned"))
    }

    @discardableResult
    private func checkGameOver() -> Bool {
        let p = position
        var r: SparringResult?
        switch p.outcome {
        case .checkmate(let winner):
            r = SparringResult(kind: winner == userColor ? .win : .loss, reason: "Checkmate")
        case .stalemate: r = SparringResult(kind: .draw, reason: "Stalemate")
        case .insufficientMaterial: r = SparringResult(kind: .draw, reason: "Insufficient material")
        case .fiftyMoveRule: r = SparringResult(kind: .draw, reason: "50-move rule")
        case nil:
            let key = p.repetitionKey
            if positions.filter({ $0.repetitionKey == key }).count >= 3 {
                r = SparringResult(kind: .draw, reason: "Repetition")
            }
        }
        guard let r else { return false }
        finish(r)
        return true
    }

    private func finish(_ r: SparringResult) {
        board.interactive = false
        withAnimation(.smooth) { result = r }
        switch r.kind {
        case .win: Haptics.success()
        case .loss: Haptics.failure()
        case .draw:
            Haptics.warning()
            if r.reason == "Repetition" || r.reason == "50-move rule" { Sounds.play(.draw, after: 0.3) }
        }
    }

    /// The finished game as a ChessGame, ready for Stockfish review in Games.
    func makeGame(username: String) -> ChessGame? {
        guard let result, !moves.isEmpty else { return nil }
        let me = username.isEmpty ? "You" : username
        let partner = "Sparring \(SparringLevel.label(opponentBand))"
        let codes = result.codes(userColor: userColor)
        let resultTag: String
        switch (result.kind, userColor) {
        case (.draw, _): resultTag = "1/2-1/2"
        case (.win, .white), (.loss, .black): resultTag = "1-0"
        default: resultTag = "0-1"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy.MM.dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        var pgn = """
        [Event "Outpost sparring"]
        [Site "Outpost"]
        [Date "\(df.string(from: startedAt))"]
        [White "\(userColor == .white ? me : partner)"]
        [Black "\(userColor == .black ? me : partner)"]
        [Result "\(resultTag)"]


        """
        var body: [String] = []
        for (i, m) in moves.enumerated() {
            if i % 2 == 0 { body.append("\(i / 2 + 1).") }
            body.append(positions[i].san(m))
        }
        body.append(resultTag)
        pgn += body.joined(separator: " ")

        let opponentRating = SparringLevel.elo(opponentBand)
        let white = GamePlayer(username: userColor == .white ? me : partner,
                               rating: userColor == .white ? nil : opponentRating, result: codes.white)
        let black = GamePlayer(username: userColor == .black ? me : partner,
                               rating: userColor == .black ? nil : opponentRating, result: codes.black)
        return ChessGame(id: "sparring-\(Int(startedAt.timeIntervalSince1970))", url: nil, pgn: pgn,
                         endTime: Date(), timeClass: "sparring", white: white, black: black,
                         userColor: userColor, userColorKnown: true, source: .sparring, analysis: nil)
    }
}

// MARK: - Setup

struct SparringSetupView: View {
    /// Best guess at the user's playing strength (latest chess.com rating), if known.
    let suggestedRating: Int?
    var onReview: (ChessGame) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("sparring.band") private var storedBand = 0
    @AppStorage("sparring.side") private var storedSide = SparringSide.random.rawValue
    @State private var band = 1200
    @State private var game: SparringGameConfig?

    private var bandIndex: Int { SparringLevel.bands.firstIndex(of: band) ?? 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "person.2.fill")
                            .font(.title)
                            .foregroundStyle(Theme.accent)
                        Text("A partner who plays like a person at your level: same habits, same kinds of slips, all game long.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Partner's rating").font(.headline)
                            Spacer()
                            Text(SparringLevel.label(band))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(Theme.accent)
                                .contentTransition(.numericText())
                        }
                        Slider(value: Binding(get: { Double(bandIndex) },
                                              set: { band = SparringLevel.bands[Int($0.rounded())] }),
                               in: 0...Double(SparringLevel.bands.count - 1), step: 1)
                            .tint(Theme.accent)
                            .accessibilityLabel("Partner's rating")
                            .accessibilityValue(SparringLevel.label(band))
                            .onChange(of: band) { _, _ in Haptics.tap() }
                        if let r = suggestedRating {
                            Button {
                                withAnimation { band = SparringLevel.band(for: r) }
                            } label: {
                                Label("Your chess.com rating: \(r)", systemImage: "person.crop.circle")
                                    .font(.footnote)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("You play").font(.headline)
                        Picker("You play", selection: $storedSide) {
                            ForEach(SparringSide.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .card()

                    if !MaiaEngine.isBundled {
                        Label("The sparring model isn't in this build.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }

                    Button("Start game") {
                        storedBand = band
                        let side = (SparringSide(rawValue: storedSide) ?? .random).resolve()
                        game = SparringGameConfig(userColor: side, band: band,
                                                  userElo: suggestedRating ?? SparringLevel.elo(band))
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!MaiaEngine.isBundled)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sparring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear {
                if storedBand > 0 { band = storedBand }
                else if let r = suggestedRating { band = SparringLevel.band(for: r) }
                Task { await MaiaEngine.shared.load() } // warm up while the user picks
            }
            .fullScreenCover(item: $game) { cfg in
                // The presenter dismisses this whole flow, then opens the review.
                SparringGameView(config: cfg, onReview: onReview)
            }
        }
    }
}

struct SparringGameConfig: Identifiable {
    let id = UUID()
    let userColor: PieceColor
    let band: Int
    let userElo: Int
}

// MARK: - Game

struct SparringGameView: View {
    let config: SparringGameConfig
    var onReview: (ChessGame) -> Void

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller: SparringController
    @State private var confirmResign = false

    init(config: SparringGameConfig, onReview: @escaping (ChessGame) -> Void) {
        self.config = config
        self.onReview = onReview
        _controller = StateObject(wrappedValue: SparringController(userColor: config.userColor,
                                                                   opponentBand: config.band,
                                                                   userElo: config.userElo))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
            playerRow(name: "Partner", detail: SparringLevel.label(config.band),
                      color: config.userColor.opposite, active: controller.thinking)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
            BoardView(model: controller.board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.horizontal, 6)
            playerRow(name: "You", detail: nil, color: config.userColor,
                      active: controller.result == nil && !controller.thinking && controller.position.turn == config.userColor)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
            Spacer(minLength: 8)
            bottomArea
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .background(Color(.systemBackground))
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .confirmationDialog("Resign this game?", isPresented: $confirmResign, titleVisibility: .visible) {
            Button("Resign", role: .destructive) { controller.resign() }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                controller.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            Spacer()
            Text("Sparring").font(.headline)
            Spacer()
            Color.clear.frame(width: 34, height: 34)
        }
    }

    private func playerRow(name: String, detail: String?, color: PieceColor, active: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color == .white ? Color.white : Color.black)
                .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                .frame(width: 14, height: 14)
            Text(name).font(.subheadline.weight(.semibold))
            if let detail {
                Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            if active {
                if name == "Partner" {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Your move").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: active)
    }

    @ViewBuilder private var bottomArea: some View {
        if let r = controller.result {
            VStack(spacing: 12) {
                VStack(spacing: 4) {
                    Text(r.title).font(.title2.weight(.bold))
                        .foregroundStyle(r.kind == .win ? Theme.success : r.kind == .loss ? Theme.failure : .primary)
                    Text("\(r.reason) · \((controller.moves.count + 1) / 2) moves")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .card()
                if controller.moves.count >= 2, let g = controller.makeGame(username: store.state.settings.username) {
                    Button {
                        onReview(g)
                    } label: {
                        Label("Review with Stockfish", systemImage: "cpu")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                Button("Done") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controller.engineMissing {
            Label("The sparring model couldn't load on this device.", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Theme.warning)
        } else {
            HStack(spacing: 12) {
                Button {
                    controller.takeBack()
                } label: {
                    Label("Take back", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!controller.canTakeBack)
                Button {
                    confirmResign = true
                } label: {
                    Label("Resign", systemImage: "flag")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(controller.moves.isEmpty)
            }
        }
    }
}
