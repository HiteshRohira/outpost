import Foundation
import ChessKitEngine

/// One engine line, already converted to White's view.
struct EngineLine: Sendable, Hashable {
    var eval: Eval
    var pv: [String]
    var depth: Int
    var multipv: Int
    var move: String? { pv.first }
}

/// Serializes searches on a single Stockfish instance.
///
/// ChessKitEngine yields each response from its own Task, so order isn't guaranteed.
/// We keep the deepest info per line, drop infos whose first move isn't legal in the
/// position being searched, and wait a moment after `bestmove` for stragglers.
/// A search that ends without its `bestmove` (cancel or timeout) is stopped and synced
/// with `isready` before the next search may start.
actor StockfishService {
    static let shared = StockfishService()

    private var engine: Engine?
    private var listener: Task<Void, Never>?
    private var ready = false
    private var startTask: Task<Bool, Never>?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var currentMultiPV = 1

    private final class Search {
        let id: Int
        let legal: Set<String>
        let turn: PieceColor
        var lines: [Int: EngineLine] = [:]
        var gotBest = false
        var sentGo = false
        var cancelled = false
        var finished = false
        var continuation: CheckedContinuation<[EngineLine], Never>?
        var timeoutTask: Task<Void, Never>?
        init(id: Int, legal: Set<String>, turn: PieceColor) {
            self.id = id
            self.legal = legal
            self.turn = turn
        }
    }

    private var search: Search?
    private var nextId = 0
    private var readyWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var nextReadyToken = 0

    // MARK: Lifecycle

    func start() async -> Bool {
        if ready { return true }
        if let startTask { return await startTask.value }
        let t = Task { await self.boot() }
        startTask = t
        let ok = await t.value
        if !ok { startTask = nil }
        return ok
    }

    private func boot() async -> Bool {
        Log.engine.info("Stockfish starting")
        let e = Engine(type: .stockfish)
        engine = e
        await e.start(coreCount: 3, multipv: 1)
        // isRunning flips only after readyok and initial setup.
        var waited = 0
        while await !e.isRunning {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 50
            if waited > 15_000 { Log.engine.error("Stockfish didn't start within 15 s"); return false }
        }
        guard let stream = await e.responseStream else { Log.engine.error("Stockfish has no response stream"); return false }
        listener = Task { [weak self] in
            for await r in stream {
                await self?.handle(r)
            }
        }
        // Let the setup options (NNUE files, threads) go through first.
        try? await Task.sleep(for: .milliseconds(300))
        await e.send(command: .setoption(id: "Hash", value: "32"))
        await waitReady(e)
        ready = true
        Log.engine.info("Stockfish ready after \(waited) ms")
        return true
    }

    /// Sends `isready` and waits for `readyok` (or 8 s).
    private func waitReady(_ e: Engine) async {
        nextReadyToken += 1
        let token = nextReadyToken
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            readyWaiters[token] = c
            Task { await e.send(command: .isready) }
            Task {
                try? await Task.sleep(for: .seconds(8))
                self.resumeReady(token)
            }
        }
    }

    private func resumeReady(_ token: Int? = nil) {
        if let token {
            readyWaiters.removeValue(forKey: token)?.resume()
        } else {
            let all = readyWaiters.values
            readyWaiters = [:]
            all.forEach { $0.resume() }
        }
    }

    // MARK: Responses

    private func handle(_ r: EngineResponse) {
        switch r {
        case .readyok:
            resumeReady()
        case .info(let info):
            guard let s = search, !s.finished, let depth = info.depth, let pv = info.pv, let first = pv.first,
                  s.legal.contains(first), let score = info.score else { return }
            if score.lowerbound == true || score.upperbound == true { return }
            let k = info.multipv ?? 1
            if let existing = s.lines[k], existing.depth > depth { return }
            let sign = s.turn == .white ? 1 : -1
            var e = Eval()
            if let m = score.mate { e.mate = m * sign; e.cp = (m > 0 ? 10_000 : -10_000) * sign }
            else if let cp = score.cp { e.cp = Int(cp.rounded()) * sign }
            else { return }
            s.lines[k] = EngineLine(eval: e, pv: pv, depth: depth, multipv: k)
        case .bestmove(let move, _):
            guard let s = search, s.sentGo, !s.gotBest, s.legal.contains(move) || move == "(none)" else { return }
            s.gotBest = true
            let id = s.id
            Task {
                // `info` lines are delivered on their own tasks and can trail `bestmove`;
                // give them a little longer when nothing usable has arrived yet.
                try? await Task.sleep(for: .milliseconds(60))
                if let cur = self.search, cur.id == id, cur.lines.isEmpty {
                    try? await Task.sleep(for: .milliseconds(240))
                }
                self.finish(id)
            }
        default:
            break
        }
    }

    private func finish(_ id: Int) {
        guard let s = search, s.id == id, !s.finished else { return }
        s.finished = true
        s.timeoutTask?.cancel()
        s.timeoutTask = nil
        let lines = s.cancelled ? [] : s.lines.values.sorted { $0.multipv < $1.multipv }
        s.continuation?.resume(returning: lines)
        s.continuation = nil
    }

    // MARK: Searching

    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    /// Benchmarks Stockfish at depth 12 on 3 representative middlegame positions (excluding engine startup)
    /// and returns the average milliseconds per move on this device, or nil if cancelled/unavailable.
    func benchmark() async -> Double? {
        guard await start() else { return nil }
        let fens = [
            // Italian / Giuoco Piano middlegame
            "r1bq1rk1/ppp2ppp/2np1n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1 w - - 0 7",
            // Sicilian Najdorf middlegame
            "r2q1rk1/1p1bbppp/p1np1n2/4p3/4P3/1NN1BP2/PPPQ2PP/2KR1B1R w - - 0 11",
            // Queen's Gambit Declined middlegame
            "r2q1rk1/pp1nbppp/2p1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R1BQ1RK1 w - - 2 9",
        ]
        let positions = fens.compactMap(Position.init(fen:))
        guard !positions.isEmpty else { return nil }

        // Quick warm-up so thread pool & NNUE caches are hot before timing.
        _ = await analyse(positions[0], depth: 6, multipv: 1, maxMillis: 1000)
        if Task.isCancelled { return nil }

        let clock = ContinuousClock()
        let start = clock.now
        var completed = 0
        for pos in positions {
            if Task.isCancelled { return nil }
            let lines = await analyse(pos, depth: 12, multipv: 1, maxMillis: AnalysisLevel.balanced.maxMillisPerMove)
            if Task.isCancelled || lines.isEmpty { return nil }
            completed += 1
        }
        guard completed > 0 else { return nil }
        let elapsed = start.duration(to: clock.now)
        let totalMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        return max(15.0, totalMs / Double(completed))
    }

    /// Searches `position` to `depth` (or `maxMillis`, whichever comes first). Returns lines sorted
    /// by multipv (best first), or an empty array when cancelled or the engine is unavailable.
    func analyse(_ position: Position, depth: Int, multipv: Int = 1, maxMillis: Int = 1500) async -> [EngineLine] {
        guard await start(), let engine else { return [] }
        let legal = Set(position.legalMoves.map(\.uci))
        guard !legal.isEmpty, !Task.isCancelled else { return [] }
        await acquire()
        defer { release() }
        if Task.isCancelled { return [] }
        if multipv != currentMultiPV {
            await engine.send(command: .setoption(id: "MultiPV", value: "\(multipv)"))
            currentMultiPV = multipv
        }
        if Task.isCancelled { return [] }

        nextId += 1
        let s = Search(id: nextId, legal: legal, turn: position.turn)
        let id = s.id
        search = s
        let fen = position.fen
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<[EngineLine], Never>) in
                s.continuation = c
                // Safety net if bestmove never arrives. The search itself stops at `maxMillis`.
                s.timeoutTask = Task {
                    try? await Task.sleep(for: .milliseconds(maxMillis + 5_000))
                    guard !Task.isCancelled else { return }
                    await self.timeout(id)
                }
                Task { await self.go(id, fen: fen, depth: depth, maxMillis: maxMillis) }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }

        // If the engine may still be searching, stop it and sync before the next search.
        if s.sentGo && !s.gotBest {
            await engine.send(command: .stop)
            await waitReady(engine)
            try? await Task.sleep(for: .milliseconds(60))
        }
        if search === s { search = nil }
        return result
    }

    private func go(_ id: Int, fen: String, depth: Int, maxMillis: Int) async {
        guard let engine, let s = search, s.id == id, !s.finished else { return }
        if s.cancelled { finish(id); return }
        await engine.send(command: .position(.fen(fen)))
        if s.cancelled { finish(id); return }
        // Mark before sending so a fast bestmove isn't dropped while we await.
        s.sentGo = true
        // Depth target with a time cap, so a slow or busy device stays responsive.
        await engine.send(command: .go(depth: depth, movetime: maxMillis))
        // Cancelled while we were sending: stop now that `go` is out.
        if s.cancelled, !s.gotBest { await engine.send(command: .stop) }
    }

    private func timeout(_ id: Int) async {
        guard let s = search, s.id == id, !s.finished else { return }
        Log.engine.error("Search \(id) timed out (go sent: \(s.sentGo), lines: \(s.lines.count))")
        if s.sentGo { await engine?.send(command: .stop) }
        try? await Task.sleep(for: .milliseconds(200))
        finish(id)
    }

    /// Stops the current search; its bestmove (or a 2 s fallback) then completes it.
    private func cancel(_ id: Int) async {
        guard let s = search, s.id == id, !s.finished else { return }
        s.cancelled = true
        // If `go` isn't out yet, `go(_:)` sees the flag and finishes or stops.
        if s.sentGo, !s.gotBest { await engine?.send(command: .stop) }
        try? await Task.sleep(for: .seconds(2))
        finish(id)
    }
}
