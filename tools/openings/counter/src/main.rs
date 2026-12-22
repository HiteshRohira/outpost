//! Counts which moves people play in each opening position, per rating band.
//!
//!   zstd -dc 2026-11.pgn.zst | counter counts-2026-11.tsv
//!
//! Output rows: position (FEN without move counters), move (UCI), then for each band
//! games:mover_points, where a win is 2 points and a draw 1.
use rustc_hash::FxHashMap;
use shakmaty::{fen::Fen, san::SanPlus, zobrist::{Zobrist64, ZobristHash}, CastlingMode, Chess, Color, EnPassantMode, Position};
use std::io::{BufRead, BufReader, BufWriter, Write};

/// Half-moves counted per game: ten moves each.
const PLIES: usize = 20;
/// Lichess ratings. Must match `OpeningData.bandFloors` in the app.
const FLOORS: [u32; 6] = [0, 1100, 1300, 1500, 1700, 2000];
const BANDS: usize = FLOORS.len();
/// Positions seen fewer times than this are left out of the output.
const MIN_GAMES: u32 = 5;

#[derive(Default, Clone, Copy)]
struct Tally { games: [u32; BANDS], points: [u32; BANDS] }

struct Node { fen: String, moves: Vec<(String, Tally)> }

fn band(rating: u32) -> usize { FLOORS.iter().rposition(|f| rating >= *f).unwrap() }

fn number(line: &str) -> u32 {
    line.split('"').nth(1).and_then(|v| v.parse().ok()).unwrap_or(0)
}

/// Move tokens of a PGN body, without comments, numbers, marks or the result.
fn tokens(line: &str) -> impl Iterator<Item = &str> {
    let mut depth = 0u32;
    line.split_ascii_whitespace().filter(move |t| {
        if t.starts_with('{') { depth += 1; }
        let inside = depth > 0;
        if t.ends_with('}') { depth = depth.saturating_sub(1); }
        !inside && !t.as_bytes()[0].is_ascii_digit() && !t.starts_with('*')
    })
}

fn main() {
    let out = std::env::args().nth(1).expect("usage: counter output.tsv");
    let mut input = BufReader::with_capacity(1 << 20, std::io::stdin().lock());
    let mut table: FxHashMap<u64, Node> = FxHashMap::default();
    let (mut total, mut used, mut bad) = (0u64, 0u64, 0u64);
    let mut per_band = [0u64; BANDS];
    let (mut white, mut black, mut skip) = (0u32, 0u32, false);
    let mut result = (0u32, 0u32);
    let mut raw = Vec::new();
    loop {
        raw.clear();
        // A download that stops mid-file ends here; everything before the cut still counts.
        if input.read_until(b'\n', &mut raw).unwrap_or(0) == 0 { break; }
        let Ok(line) = std::str::from_utf8(&raw) else { continue };
        if line.starts_with('[') {
            if line.starts_with("[Event ") {
                let l = line.to_ascii_lowercase();
                // Bullet is mostly habit and mouse speed, so it would blur what people choose.
                skip = l.contains("bullet");
                white = 0; black = 0; result = (0, 0);
            } else if line.starts_with("[WhiteElo ") { white = number(line) }
            else if line.starts_with("[BlackElo ") { black = number(line) }
            else if line.starts_with("[Result ") {
                result = if line.contains("1-0") { (2, 0) } else if line.contains("0-1") { (0, 2) }
                    else if line.contains("1/2") { (1, 1) } else { (0, 0) };
            }
            else if line.starts_with("[WhiteTitle \"BOT") || line.starts_with("[BlackTitle \"BOT") { skip = true }
            continue;
        }
        if !line.starts_with("1. ") { continue }
        total += 1;
        if skip || white == 0 || black == 0 || white.abs_diff(black) > 200 || result == (0, 0) { continue }
        let b = band((white + black) / 2);
        used += 1;
        per_band[b] += 1;
        let mut pos = Chess::default();
        for t in tokens(line).take(PLIES) {
            let Ok(san) = t.trim_end_matches(['?', '!']).parse::<SanPlus>() else { bad += 1; break };
            let Ok(m) = san.san.to_move(&pos) else { bad += 1; break };
            let key: Zobrist64 = pos.zobrist_hash(EnPassantMode::Legal);
            let node = table.entry(key.0).or_insert_with(|| Node {
                fen: Fen::from_position(pos.clone(), EnPassantMode::Legal).to_string().rsplitn(3, ' ').last().unwrap().to_string(),
                moves: Vec::new(),
            });
            let uci = m.to_uci(CastlingMode::Standard).to_string();
            let points = if pos.turn() == Color::White { result.0 } else { result.1 };
            let i = match node.moves.iter().position(|(u, _)| *u == uci) {
                Some(i) => i,
                None => { node.moves.push((uci, Tally::default())); node.moves.len() - 1 }
            };
            node.moves[i].1.games[b] += 1;
            node.moves[i].1.points[b] += points;
            pos.play_unchecked(&m);
        }
        // Keep memory in check: drop positions met once. Real lines come back; one-offs don't matter.
        if table.len() > 14_000_000 {
            table.retain(|_, n| n.moves.iter().map(|(_, t)| t.games.iter().sum::<u32>()).sum::<u32>() > 1);
        }
        if used % 250_000 == 0 { eprintln!("{used} games used, {} positions", table.len()); }
    }
    let mut w = BufWriter::new(std::fs::File::create(&out).expect("can't write output"));
    writeln!(w, "# games {used} of {total}; per band {per_band:?}; unreadable {bad}").unwrap();
    let mut kept = 0;
    for n in table.values() {
        if n.moves.iter().map(|(_, t)| t.games.iter().sum::<u32>()).sum::<u32>() < MIN_GAMES { continue }
        kept += 1;
        for (uci, t) in &n.moves {
            write!(w, "{}\t{}", n.fen, uci).unwrap();
            for b in 0..BANDS { write!(w, "\t{}:{}", t.games[b], t.points[b]).unwrap(); }
            writeln!(w).unwrap();
        }
    }
    eprintln!("{used} of {total} games used, per band {per_band:?}, {bad} unreadable, {kept} positions kept");
}
