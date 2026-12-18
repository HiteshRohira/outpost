#!/usr/bin/env python3
"""Build .chesspack files: one JSON file holding piece sets and/or board themes.

  # one piece set from a folder of 12 SVGs (wK..bP)
  tools/make_pack.py --pieces design/pieces/sets/01-stout --id stout-v2 --name "Stout v2" -o ~/Desktop/Stout.chesspack
  # a board theme (colours as hex)
  tools/make_pack.py --board "Sea glass" "#E4EFEA" "#7FA89A" -o ~/Desktop/SeaGlass.chesspack
  # both in one pack: pass --pieces and --board together
  # rebuild the 10 built-in sets bundled in the app
  tools/make_pack.py --builtins

Pieces are rasterized to PNG with rsvg-convert. Optional SVGs can ride along in the pack.
"""
import argparse, re, base64, importlib.util, json, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SETS = os.path.join(ROOT, "design", "pieces", "sets")
BUILTIN_OUT = os.path.join(ROOT, "Outpost", "Resources", "PieceSets")
CODES = [c + k for c in "wb" for k in "KQRBNP"]
SIZE = 384

def png(svg_path, size=SIZE):
    with tempfile.NamedTemporaryFile(suffix=".png") as t:
        subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-b", "none", svg_path, "-o", t.name], check=True)
        subprocess.run(["oxipng", "-q", "-o", "3", t.name], check=False, stderr=subprocess.DEVNULL) if _has("oxipng") else None
        return open(t.name, "rb").read()

def _has(tool):
    return subprocess.run(["which", tool], capture_output=True).returncode == 0

def piece_set(svg_dir, sid, name, revision=1, with_svg=True):
    for c in CODES:
        if not os.path.exists(os.path.join(svg_dir, c + ".svg")):
            sys.exit(f"missing {c}.svg in {svg_dir}")
    entry = {"id": sid, "name": name, "revision": revision,
             "images": {c: base64.b64encode(png(os.path.join(svg_dir, c + ".svg"))).decode() for c in CODES}}
    if with_svg:
        entry["svg"] = {c: open(os.path.join(svg_dir, c + ".svg")).read() for c in CODES}
    return entry

HEX = re.compile(r"^#?[0-9A-Fa-f]{6}$")

def slugify(s):
    return re.sub(r"-+", "-", "".join(ch if (ch.isascii() and ch.isalnum()) else "-" for ch in s.lower())).strip("-")

def board(name, light, dark, sid=None):
    slug = slugify(sid or name)
    if not name.strip() or not slug:
        sys.exit(f"board name/id {name!r} gives an empty id; pass --board-id")
    for c in (light, dark):
        if not HEX.match(c):
            sys.exit(f"bad colour {c!r}: use #RRGGBB")
    norm = lambda c: "#" + c.lstrip("#").upper()
    return {"id": slug, "name": name.strip(), "light": norm(light), "dark": norm(dark)}

def write(path, pack):
    pack = {"format": "outpost-pack", "version": 1, **pack}
    with open(path, "w") as fh:
        json.dump(pack, fh, separators=(",", ":"))
    print(f"wrote {path} ({os.path.getsize(path) // 1024} KB)")

def builtins():
    spec = importlib.util.spec_from_file_location("g", os.path.join(SETS, "generate_variants.py"))
    g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
    os.makedirs(BUILTIN_OUT, exist_ok=True)
    for vid, title, blurb, _ in g.VARIANTS:
        ps = piece_set(os.path.join(SETS, vid), vid, title, with_svg=False)
        ps["blurb"] = blurb
        write(os.path.join(BUILTIN_OUT, f"{vid}.chesspack"), {"name": title, "pieceSets": [ps]})

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pieces", help="folder with the 12 SVGs wK..bP")
    ap.add_argument("--id"); ap.add_argument("--name"); ap.add_argument("--revision", type=int, default=1)
    ap.add_argument("--board", nargs=3, metavar=("NAME", "LIGHT", "DARK"))
    ap.add_argument("--board-id", help="stable id for the board, so a later pack updates it (default: from NAME)")
    ap.add_argument("--builtins", action="store_true")
    ap.add_argument("-o", "--out")
    a = ap.parse_args()
    if a.builtins:
        builtins(); sys.exit()
    if not (a.pieces or a.board) or not a.out:
        ap.error("give --pieces and/or --board, and -o")
    pack = {"name": a.name or (a.board[0] if a.board else "Pieces")}
    if a.pieces:
        sid = slugify(a.id or os.path.basename(os.path.normpath(a.pieces)))
        if not sid:
            sys.exit("piece set id is empty; pass --id")
        pack["pieceSets"] = [piece_set(a.pieces, sid, a.name or sid, a.revision)]
    if a.board:
        pack["boardThemes"] = [board(*a.board, sid=a.board_id or (None if a.pieces else a.id))]
    write(os.path.expanduser(a.out), pack)
