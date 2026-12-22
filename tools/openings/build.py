#!/usr/bin/env python3
"""Turns move counts into the opening data that ships with the app.

  build.py select counts-*.tsv            how many positions and moves would be kept
  build.py grade  counts-*.tsv            grade them with Stockfish (cached, so it can stop and resume)
  build.py pack   counts-*.tsv -o openings.bin
  build.py show   counts-*.tsv "d4 d5 Bf4"

Needs `pip install chess` and a Stockfish binary (--stockfish).
"""
import argparse, collections, heapq, math, os, sqlite3, struct, sys, threading, queue
import chess, chess.engine

BANDS = ["<1100", "1100-1299", "1300-1499", "1500-1699", "1700-1999", "2000+"]
HOME = os.path.expanduser("~/projects/chess-app-data")
# Everything gets a quick look; the openings people study are then graded again, deeper.
# Against 1M-node searches: 30k is off by about 1.1 win% on average and at worst 11, 100k by 0.9 and 5.
QUICK, DEEP = 40_000, 200_000


# ---------- counts ----------

def load(paths, min_total):
    """position -> {move: [[games, mover points] per band]}, summed over files, rare positions dropped."""
    pos = collections.defaultdict(dict)
    for path in paths:
        with open(path) as f:
            for line in f:
                if line[0] == "#":
                    print(os.path.basename(path), line[2:].strip(), file=sys.stderr); continue
                fen, uci, *cells = line.rstrip("\n").split("\t")
                row = pos[fen].get(uci)
                if row is None: row = pos[fen][uci] = [[0, 0] for _ in BANDS]
                for r, c in zip(row, cells):
                    if c != "0:0":
                        g, p = c.split(":"); r[0] += int(g); r[1] += int(p)
    return {f: m for f, m in pos.items() if total(m) >= min_total}


def games(row): return sum(c[0] for c in row)
def total(moves): return sum(games(r) for r in moves.values())


# ---------- which positions to keep ----------

def child(fen, uci):
    b = chess.Board(fen + " 0 1"); b.push_uci(uci)
    return b.fen(en_passant="legal").rsplit(" ", 2)[0]


def is_london(fen):
    """White has a pawn on d4, the bishop out on the b8-h2 line, and hasn't played c4."""
    b = chess.Board(fen + " 0 1")
    P = lambda s: b.piece_at(chess.parse_square(s))
    return (str(P("d4")) == "P" and any(str(P(s)) == "B" for s in ("f4", "g3", "h2"))
            and any(str(P(s)) == "P" for s in ("c2", "c3")))


# The openings in OpeningCatalog.swift, by the line that starts them. The London is found by its setup instead.
STUDIED = {
    "Italian Game": "e4 e5 Nf3 Nc6 Bc4", "Ruy Lopez": "e4 e5 Nf3 Nc6 Bb5", "Scotch Game": "e4 e5 Nf3 Nc6 d4",
    "Vienna Game": "e4 e5 Nc3", "Queen's Gambit": "d4 d5 c4", "English Opening": "c4",
    "Caro-Kann": "e4 c6", "French Defense": "e4 e6", "Sicilian Defense": "e4 c5", "King's Pawn Game": "e4 e5",
    "Scandinavian Defense": "e4 d5", "Pirc Defense": "e4 d6",
    "Queen's Gambit Declined": "d4 d5 c4 e6", "Slav Defense": "d4 d5 c4 c6", "King's Indian Defense": "d4 Nf6 c4 g6",
    "Nimzo-Indian Defense": "d4 Nf6 c4 e6 Nc3 Bb4", "Dutch Defense": "d4 f5",
}


def after(line):
    b = chess.Board()
    for m in line.split(): b.push_san(m)
    return b.fen(en_passant="legal").rsplit(" ", 2)[0]


def busiest(pos, root, limit):
    """The most played positions that come out of `root`, at most `limit` of them."""
    seen, out, todo = {root}, set(), [(-total(pos.get(root, {})), root)]
    while todo and len(out) < limit:
        _, f = heapq.heappop(todo)
        if f not in pos: continue
        out.add(f)
        for u, r in pos[f].items():
            if games(r) >= 5 and (c := child(f, u)) not in seen and c in pos:
                seen.add(c); heapq.heappush(todo, (-total(pos[c]), c))
    return out


def studied_positions(pos, limit):
    """Rare openings go as deep as popular ones: each gets the same number of positions.
    The London and the Caro-Kann came first and were graded in full, so they keep everything."""
    out = {f for f in pos if is_london(f)}
    for name, line in STUDIED.items(): out |= busiest(pos, after(line), len(pos) if name == "Caro-Kann" else limit)
    return out


def select(pos, common, course, studied):
    """Every position seen often, plus rarer ones inside the openings people can study."""
    keep = {}
    for fen, moves in pos.items():
        n = total(moves)
        if n < (course if fen in studied else common): continue
        # The partner never picks anything under 1% (OpeningPartner.realShare), so don't ship it.
        per = [sum(r[i][0] for r in moves.values()) for i in range(len(BANDS))]
        kept = {u: r for u, r in moves.items()
                if games(r) >= max(4, 0.01 * n) or any(c[0] >= 8 and c[0] >= 0.025 * t for c, t in zip(r, per))}
        if kept: keep[fen] = kept
    return keep


START = chess.Board().fen().rsplit(" ", 2)[0]


# ---------- Stockfish ----------

def cache():
    os.makedirs(HOME, exist_ok=True)
    db = sqlite3.connect(os.path.join(HOME, "opening-evals.sqlite"), check_same_thread=False, timeout=60)
    db.execute("create table if not exists eval (fen text primary key, white_win real, best text, nodes int)")
    return db


def win(cp):  # same curve as WinMath.winPercent in the app
    c = max(-1500, min(1500, cp))
    return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * c)) - 1)


def grade(keep, stockfish, workers, nodes):
    db = cache()
    have = {r[0] for r in db.execute("select fen from eval where nodes = 0 or nodes >= ?", (nodes,))}
    # Busiest positions first, each with all its replies, so stopping early still leaves something usable.
    order = {}
    for fen in sorted(keep, key=lambda f: -total(keep[f])):
        order[fen] = None
        for u in keep[fen]: order[child(fen, u)] = None
    todo = [f for f in order if f not in have]
    print(f"{len(order)} positions to know, {len(todo)} still to grade at {nodes} nodes", flush=True)
    jobs, done, lock = queue.SimpleQueue(), [0], threading.Lock()
    for f in todo: jobs.put(f)

    def work():
        eng = chess.engine.SimpleEngine.popen_uci(["nice", "-n", "10", stockfish])
        eng.configure({"Threads": 1, "Hash": 64})
        out = []
        def flush():
            with lock:
                db.executemany("insert or replace into eval values (?,?,?,?)", out); db.commit()
                done[0] += len(out); out.clear()
                print(f"{done[0]}/{len(todo)}", flush=True)
        while True:
            try: fen = jobs.get_nowait()
            except queue.Empty: break
            b = chess.Board(fen + " 0 1")
            if b.is_checkmate(): out.append((fen, 0.0 if b.turn else 100.0, None, 0)); continue
            if b.is_stalemate(): out.append((fen, 50.0, None, 0)); continue
            info = eng.analyse(b, chess.engine.Limit(nodes=nodes))
            s = info["score"].white()
            w = (100.0 if s.mate() > 0 else 0.0) if s.is_mate() else win(s.score())
            out.append((fen, w, info["pv"][0].uci() if info.get("pv") else None, nodes))
            if len(out) >= 200: flush()
        if out: flush()
        eng.quit()
    ts = [threading.Thread(target=work) for _ in range(workers)]
    [t.start() for t in ts]; [t.join() for t in ts]


def unsure(keep):
    """Only the moves whose verdict a deeper look could change: near the lines between strong (3), fine and mistake (8)."""
    out = {}
    for fen, (_, moves) in graded(keep).items():
        near = {u: keep[fen][u] for u, (_, drop) in moves.items() if (2 <= drop <= 5 or 6 <= drop <= 12) and u in keep[fen]}
        if near: out[fen] = near
    return out


def graded(keep):
    """Adds Stockfish's verdict: position -> (win% for the mover, {move: (row, win% given up)})."""
    ev = {f: (w, b) for f, w, b in cache().execute("select fen, white_win, best from eval")}
    out, missing = {}, 0
    for fen, moves in keep.items():
        white = " w " in fen
        mine = lambda w: w if white else 100 - w
        if fen not in ev: missing += 1; continue
        w0, best = ev[fen]
        after = {u: mine(ev[c][0]) for u in moves if (c := child(fen, u)) in ev}
        if len(after) < len(moves): missing += 1; continue
        top = max([mine(w0), *after.values()])
        ms = {u: (moves[u], max(0.0, top - w)) for u, w in after.items()}
        # The best move ships even when nobody plays it, so the app can always show it.
        if best and best not in ms: ms[best] = ([[0, 0] for _ in BANDS], 0.0)
        out[fen] = (top, ms)
    if missing: print(f"{missing} positions aren't graded yet and were left out", file=sys.stderr)
    return out


# ---------- file for the app ----------

def key(fen):
    """FNV-1a of 'pieces turn castling'. The app does the same in OpeningData.key(for:)."""
    h = 0xcbf29ce484222325
    for c in " ".join(fen.split(" ")[:3]).encode(): h = ((h ^ c) * 0x100000001b3) & 0xffffffffffffffff
    return h


def move16(uci):
    sq = lambda s: (ord(s[0]) - 97) + 8 * (int(s[1]) - 1)
    return sq(uci[:2]) | sq(uci[2:4]) << 6 | (" nbrq".index(uci[4]) if len(uci) > 4 else 0) << 12


def pack(data, out):
    """Little-endian. Header: 'OPN2', bands u8, 3 spare, positions u32, moves u32.
    Then keys u64[], first move index u32[], position info (win%*2 u8, log2 games per band u8[6], move count u8)[],
    then moves (move u16, share*255 per band u8[6], win% given up *2 u8, mover's score% u8)[]."""
    merged = {}
    for fen, v in data.items():  # positions that differ only in en passant rights: keep the common one
        k = key(fen)
        n = sum(games(r) for r, _ in v[1].values())
        if k not in merged or merged[k][0] < n: merged[k] = (n, v)
    keys, first, info, mv = b"", b"", b"", b""
    ks = sorted(merged); count = 0
    pk, pf, pi, pm = [], [], [], []
    for k in ks:
        top, ms = merged[k][1]
        per = [sum(r[i][0] for r, _ in ms.values()) for i in range(len(BANDS))]
        order = sorted(ms.items(), key=lambda x: -games(x[1][0]))[:255]
        pk.append(struct.pack("<Q", k)); pf.append(struct.pack("<I", count))
        pi.append(struct.pack("<B6BB", round(top * 2), *[min(255, round(8 * math.log2(1 + n))) for n in per], len(order)))
        for u, (r, drop) in order:
            n, p = games(r), sum(c[1] for c in r)
            share = [round(255 * c[0] / t) if t else 0 for c, t in zip(r, per)]
            # Pull small samples towards 50% so three lucky wins don't look like a trick.
            score = round(100 * (p / 2 + 10) / (n + 20))
            pm.append(struct.pack("<H6BBB", move16(u), *share, min(255, round(drop * 2)), score))
        count += len(order)
    blob = struct.pack("<4sB3xII", b"OPN2", len(BANDS), len(ks), count) + b"".join(pk + pf + pi + pm)
    with open(out, "wb") as f: f.write(blob)
    print(f"{out}: {len(ks)} positions, {count} moves, {len(blob) / 1e6:.2f} MB")


# ---------- look around ----------

def show(pos, line, top=10):
    b = chess.Board()
    for m in line.split(): b.push_san(m)
    fen = b.fen(en_passant="legal").rsplit(" ", 2)[0]
    ev = {f: w for f, w in cache().execute("select fen, white_win from eval")}
    moves = pos.get(fen, {})
    per = [sum(r[i][0] for r in moves.values()) for i in range(len(BANDS))]
    print(f"\n{line or 'start'}  games {per}\n{'':7}" + "".join(f"{x:>11}" for x in BANDS) + "   score  eval(white)")
    for u, r in sorted(moves.items(), key=lambda x: -games(x[1]))[:top]:
        w = ev.get(child(fen, u))
        print(f"{b.san(chess.Move.from_uci(u)):7}" + "".join(f"{100 * c[0] / max(1, t):10.1f}%" for c, t in zip(r, per))
              + f"  {50 * sum(c[1] for c in r) / max(1, games(r)):5.1f}%  " + (f"{w:5.1f}" if w is not None else "    -"))


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("what", choices=["select", "grade", "pack", "show"])
    a.add_argument("rest", nargs="+")
    a.add_argument("-o", default="Outpost/Resources/openings.bin")
    a.add_argument("--common", type=int, default=900, help="keep any position seen this often")
    a.add_argument("--course", type=int, default=45, help="keep a position inside a studied opening seen this often")
    a.add_argument("--per-opening", type=int, default=1000, help="at most this many positions for each studied opening")
    a.add_argument("--stockfish", default=os.path.join(HOME, "stockfish/stockfish-macos-universal"))
    a.add_argument("--workers", type=int, default=4)
    o = a.parse_args()
    files = [r for r in o.rest if r.endswith(".tsv")]
    pos = load(files, min(o.common, o.course))
    if o.what == "show":
        for line in o.rest:
            if not line.endswith(".tsv"): show(pos, line)
        sys.exit()
    studied = studied_positions(pos, o.per_opening)
    keep = select(pos, o.common, o.course, studied)
    print(f"{len(keep)} positions, {sum(map(len, keep.values()))} moves kept")
    if o.what == "grade":
        grade(keep, o.stockfish, o.workers, QUICK)
        grade(unsure({f: m for f, m in keep.items() if f in studied and total(m) >= o.common / 3}), o.stockfish, o.workers, DEEP)
    if o.what == "pack": pack(graded(keep), o.o)
