#!/usr/bin/env python3
"""Build the bundled puzzle set from a Lichess puzzle CSV (CC0, database.lichess.org).

Usage: python3 tools/build_puzzles.py <lichess_db_puzzle.csv> Outpost/Resources/puzzles.json

For every curriculum theme it keeps up to PER_THEME well-tested puzzles, spread
evenly across rating bands so every level has material.
"""
import csv, json, random, sys
from collections import defaultdict

# Theme keys used by the app's curriculum (Lichess theme names).
THEMES = [
    "mateIn1", "hangingPiece", "backRankMate", "fork", "pin", "skewer",
    "discoveredAttack", "doubleCheck", "capturingDefender", "deflection",
    "attraction", "trappedPiece", "mateIn2", "smotheredMate", "intermezzo",
    "clearance", "interference", "xRayAttack", "sacrifice", "quietMove",
    "defensiveMove", "mateIn3", "promotion", "pawnEndgame", "rookEndgame",
    "zugzwang", "exposedKing", "kingsideAttack",
]
KEEP_TAGS = set(THEMES) | {"mateIn4", "mateIn5", "mate", "endgame", "middlegame", "opening",
                            "short", "long", "veryLong", "oneMove", "advancedPawn", "enPassant",
                            "castling", "underPromotion", "anastasiaMate", "arabianMate", "hookMate",
                            "bodenMate", "dovetailMate", "doubleBishopMate"}
PER_THEME = 260
BAND = 100
MIN_R, MAX_R = 400, 2700

def main(src, dst):
    random.seed(7)
    pools = defaultdict(lambda: defaultdict(list))  # theme -> band -> rows
    with open(src, newline="") as f:
        for row in csv.DictReader(f):
            try:
                rating = int(row["Rating"]); rd = int(row["RatingDeviation"])
                pop = int(row["Popularity"]); plays = int(row["NbPlays"])
            except ValueError:
                continue
            if rd > 85 or pop < 85 or plays < 300 or not (MIN_R <= rating < MAX_R):
                continue
            tags = row["Themes"].split()
            for t in tags:
                if t in THEMES:
                    pools[t][rating // BAND].append(row)
    chosen = {}
    for theme in THEMES:
        bands = pools[theme]
        if not bands:
            print("WARN no puzzles for", theme); continue
        keys = sorted(bands)
        per_band = max(4, PER_THEME // len(keys))
        picked = []
        for b in keys:
            rows = sorted(bands[b], key=lambda r: -int(r["NbPlays"]))[: per_band * 4]
            random.shuffle(rows)
            picked += rows[:per_band]
        for r in picked:
            chosen[r["PuzzleId"]] = r
        print(f"{theme:18s} {len(picked):4d} puzzles, ratings {keys[0]*BAND}-{keys[-1]*BAND+99}")
    out = []
    for pid, r in chosen.items():
        tags = [t for t in r["Themes"].split() if t in KEEP_TAGS]
        out.append([pid, r["FEN"], r["Moves"], int(r["Rating"]), " ".join(tags)])
    out.sort(key=lambda x: x[3])
    with open(dst, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("total", len(out))

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
