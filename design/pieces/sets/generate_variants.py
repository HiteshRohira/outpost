#!/usr/bin/env python3
"""Ten original chess piece-set SVGs (viewBox 0 0 100 100).

Run: python3 design/pieces/sets/generate_variants.py
Writes <variant>/{wK..bP}.svg for each set next to this file.
"""
import os, re, math

OUT = os.path.dirname(os.path.abspath(__file__))
BY = 90.0  # geometry baseline (bottom of every base)

# ---------------------------------------------------------------- geometry helpers
def _f(p):
    return f"{round(p[0], 2):g},{round(p[1], 2):g}"

def sym(start, segs):
    """Mirror a right-hand profile. start = bottom-right point; segs climb to x=50."""
    out, rev, cur = [f"M{_f(start)}"], [], start
    for s in segs:
        if s[0] == "L":
            out.append(f"L{_f(s[1])}"); rev.append(("L", cur)); cur = s[1]
        elif s[0] == "Q":
            out.append(f"Q{_f(s[1])} {_f(s[2])}"); rev.append(("Q", s[1], cur)); cur = s[2]
        else:
            out.append(f"C{_f(s[1])} {_f(s[2])} {_f(s[3])}"); rev.append(("C", s[2], s[1], cur)); cur = s[3]
    m = lambda q: (100 - q[0], q[1])
    for s in reversed(rev):
        if s[0] == "L":
            out.append(f"L{_f(m(s[1]))}")
        elif s[0] == "Q":
            out.append(f"Q{_f(m(s[1]))} {_f(m(s[2]))}")
        else:
            out.append(f"C{_f(m(s[1]))} {_f(m(s[2]))} {_f(m(s[3]))}")
    return " ".join(out) + " Z"

L = lambda x, y: ("L", (x, y))
C = lambda a, b, c, d, e, f: ("C", (a, b), (c, d), (e, f))
Q = lambda a, b, c, d: ("Q", (a, b), (c, d))

def tx(d, fn):
    """Apply a point function to an absolute path (M L C Q H V Z)."""
    toks = re.findall(r"[A-Za-z]|-?\d+(?:\.\d+)?", d)
    res, cmd, k, cur = [], None, 0, (0.0, 0.0)
    while k < len(toks):
        t = toks[k]
        if t.isalpha():
            cmd = t; k += 1
            res.append("L" if cmd in "HV" else t); continue
        if cmd == "H":
            px, py = float(t), cur[1]; k += 1
        elif cmd == "V":
            px, py = cur[0], float(t); k += 1
        else:
            px, py = float(toks[k]), float(toks[k + 1]); k += 2
        cur = (px, py)
        x, y = fn(px, py)
        res.append(f"{x:.2f},{y:.2f}")
    return " ".join(res)

def circ(cx, cy, r):
    return f"M{cx-r:.2f},{cy:.2f} A{r:.2f},{r:.2f} 0 1 1 {cx+r:.2f},{cy:.2f} A{r:.2f},{r:.2f} 0 1 1 {cx-r:.2f},{cy:.2f} Z"

class Shape:
    """A piece: filled parts ('p', d) / ('c', cx, cy, r), interior lines, outline-coloured marks."""
    def __init__(self):
        self.parts, self.lines, self.marks, self.fills, self.holes = [], [], [], [], []

    def transform(self, sx=1.0, sy=1.0, dx=0.0):
        fn = lambda x, y: (50 + (x - 50) * sx + dx, BY - (BY - y) * sy)
        rs = min(sx, sy) ** 0.5 if min(sx, sy) < 1 else min(sx, sy) ** 0.35
        def tp(p):
            if p[0] == "p":
                return ("p", tx(p[1], fn))
            x, y = fn(p[1], p[2]); return ("c", x, y, p[3] * rs)
        s = Shape()
        s.parts = [tp(p) for p in self.parts]
        s.lines = [tx(d, fn) for d in self.lines]
        s.marks = [tx(d, fn) for d in self.marks]
        s.fills = [tp(p) for p in self.fills]
        s.holes = [tp(p) for p in self.holes]
        return s

def pd(p):
    return p[1] if p[0] == "p" else circ(p[1], p[2], p[3])

# ---------------------------------------------------------------- bases
def base(hw, hb, body_hw, style):
    """Start point and right-profile segments for the base, ending at the body's bottom."""
    x = 50 + hw; top = BY - hb
    if style == "slab":
        return (x - 2.6, BY), [C(x - 1, BY, x, BY - 1, x, BY - 2.6), L(x - 0.9, top + 2.4),
                               C(x - 1.2, top + 0.7, x - 2.2, top, x - 3.6, top), L(50 + body_hw, top)], top
    if style == "step":
        h1 = hb * 0.5
        return (x - 2.2, BY), [C(x - 0.8, BY, x, BY - 0.8, x, BY - 2.2), L(x, BY - h1 + 1.4),
                               Q(x, BY - h1, x - 1.4, BY - h1), L(x - 3.2, BY - h1),
                               L(x - 3.6, top + 1.6), Q(x - 3.8, top, x - 5.4, top), L(50 + body_hw, top)], top
    if style == "flare":
        h1 = hb * 0.48
        return (x - 2.4, BY), [C(x - 0.9, BY, x, BY - 0.9, x, BY - 2.4), L(x - 0.4, BY - h1 + 1),
                               Q(x - 0.6, BY - h1, x - 2.2, BY - h1 - 0.4),
                               C(x - 6, BY - h1 - 1.4, 50 + body_hw + 1.2, top + 1.8, 50 + body_hw, top - 1.5)], top - 1.5
    if style == "geo":
        return (x, BY), [L(x - 2.2, top), L(50 + body_hw, top)], top
    raise ValueError(style)

def base_line(hw, hb):
    return f"M{50 - hw - 2},{BY - hb + 0.2} H{50 + hw + 2}"

# ---------------------------------------------------------------- pieces
def pawn(v):
    s = Shape(); fam = v["P"]
    hw, hb = v["bw"]["P"], v["bh"]
    bb = 14.0
    st, sg, top = base(hw, hb, bb if fam != "geo" else 12.5, v["base"])
    R = v.get("pawn_r", 12.2)
    if fam == "geo":
        sg += [L(58.2, 57.4), L(62, 57.4), L(62, 53), L(50, 53)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 41.4, R)]
    else:
        sg += [C(50 + bb - 4.6, top - 2, 57.8, top - 11, 57.8, 59)]
        if fam == "collar":
            sg += [L(60.6, 58.2), C(62, 58.1, 62, 55.2, 60.6, 55.1), L(57.4, 54.6), L(50, 53.4)]
        else:
            sg += [C(57.8, 55.6, 55, 53, 50, 52.6)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 40.6, R)]
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    if v["lines"] >= 2 and fam == "plain": s.lines.append("M41,54.6 Q50,57 59,54.6")
    return s

def rook(v):
    s = Shape(); fam = v["R"]
    hw, hb = v["bw"]["R"], v["bh"]
    bb = 16.0
    st, sg, top = base(hw, hb, bb, v["base"])
    W, T = 18.6, 22.0
    rise = [C(50 + bb - 2.6, top - 2, 64.4, top - 8, 64.4, top - 12)]
    if fam == "geo":
        sg += [L(64.8, 43), L(50 + W, 37.6), L(50 + W, T), L(60.6, T), L(60.6, 28.4), L(54.4, 28.4), L(54.4, T), L(50, T)]
    elif fam == "round":
        r = 2.6
        sg += rise + [L(64.4, 43), C(64.4, 39.4, 50 + W, 38.6, 50 + W, 35),
                      L(50 + W, T + r), Q(50 + W, T, 50 + W - r, T), L(60.6 + r, T), Q(60.6, T, 60.6, T + r),
                      L(60.6, 26.2), Q(60.6, 28.6, 58.2, 28.6), L(56.8, 28.6), Q(54.4, 28.6, 54.4, 26.2),
                      L(54.4, T + r), Q(54.4, T, 52, T), L(50, T)]
    else:
        if fam == "flare":
            sg += rise + [L(64.4, 43), C(64.4, 39.4, 50 + W, 38.6, 50 + W, 35)]
        else:
            sg += rise + [L(64.4, 37.2), L(50 + W, 36.6)]
        sg += [L(50 + W, T), L(60.6, T), L(60.6, 28.4), L(54.4, 28.4), L(54.4, T), L(50, T)]
    s.parts.append(("p", sym(st, sg)))
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    if v["lines"] >= 2: s.lines.append(f"M{50 - W - 2},36.8 H{50 + W + 2}")
    return s

def bishop(v):
    s = Shape(); fam = v["B"]
    hw, hb = v["bw"]["B"], v["bh"]
    bb = 14.5
    st, sg, top = base(hw, hb, bb, v["base"])
    if fam == "geo":
        sg += [L(58.6, 63.4), L(63, 63.4), L(63, 59.6), L(60, 59.6), L(67.6, 44), L(50, 21.6)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 18, 4.2)]
        s.marks.append("M62.4,34.6 L51.4,46.6")
    else:
        sg += [C(50 + bb - 4.6, top - 2, 58.4, top - 10, 58.6, 64.6), L(62.6, 64.2), C(64.6, 64, 64.6, 59.8, 62.6, 59.8),
               L(59.6, 59.4), C(67, 55.6, 69.6, 46, 65.8, 37), C(62.8, 30.6, 56.6, 25.6, 50, 21.6)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 17.8, 4.2)]
        if v.get("bishop_cut"):
            s.holes.append(("p", "M63.4,32.6 L66.4,36.4 L53.4,49.6 L50.2,46.2 Z"))
        else:
            s.marks.append("M62.6,34 L51.2,46.6")
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    return s

def _neck(top, bb, y, collar):
    seg = [C(50 + bb - 4.6, top - 2, 59.2, top - 10, 59.4, y)]
    if collar:
        seg += [L(63.6, y - 0.5), C(65.6, y - 0.7, 65.6, y - 4.9, 63.6, y - 4.9), L(60.6, y - 5.3)]
    return seg

def queen(v):
    s = Shape(); fam = v["Q"]
    hw, hb = v["bw"]["Q"], v["bh"]
    bb = 15.5
    st, sg, top = base(hw, hb, bb, v["base"])
    if fam == "geo":
        sg += [L(59.5, 64.4), L(63.6, 64.4), L(63.6, 60.4), L(60.6, 60.4), L(72, 37.4), L(76, 21.6),
               L(66.6, 31.2), L(60.8, 16.6), L(55.4, 29.2), L(50, 14.6)]
        s.parts.append(("p", sym(st, sg)))
    else:
        sg += _neck(top, bb, 66, v.get("collars", True))
        if fam == "balls5":
            sg += [C(65.6, 54, 69.6, 46, 71.4, 38.4), L(77.4, 23.6), C(75.2, 27.6, 72.2, 31.6, 69.8, 31.6),
                   C(67.6, 31.6, 65.6, 24.4, 64, 18.8), C(62.4, 23.6, 59.2, 29.6, 56.6, 29.6), C(53.8, 29.6, 51.4, 21.4, 50, 16)]
            s.parts.append(("p", sym(st, sg)))
            r = v.get("ball_r", 3.4)
            s.parts += [("c", 50, 14.6, r), ("c", 64, 17.4, r * 0.95), ("c", 36, 17.4, r * 0.95),
                        ("c", 77.4, 22.6, r * 0.92), ("c", 22.6, 22.6, r * 0.92)]
        elif fam == "spikes4":
            sg += [C(65.6, 54, 69.6, 46, 71.4, 37.6), L(75.4, 17.4), C(73.4, 23, 69.6, 29.6, 66.8, 29.6),
                   C(64.2, 29.6, 60.8, 19.6, 58.4, 13.4), C(56.4, 19.8, 53.4, 25, 50, 25)]
            s.parts.append(("p", sym(st, sg)))
        elif fam == "lobes":
            sg += [C(65.6, 54, 69.6, 46, 71.4, 37), C(74.8, 35.4, 78.6, 31.6, 76.8, 25.8),
                   C(75.2, 21, 69.2, 21.8, 67, 27.2), C(65.6, 20.6, 58.4, 17.2, 54.6, 21.2),
                   C(53.6, 17.6, 51.2, 15.8, 50, 15.6)]
            s.parts.append(("p", sym(st, sg)))
            s.parts += [("c", 50, 13.2, 3.4)]
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    if v["lines"] >= 2 and v.get("queen_band", True): s.lines.append("M28,40.6 Q50,45 72,40.6")
    return s

def king(v):
    s = Shape(); fam = v["K"]
    hw, hb = v["bw"]["K"], v["bh"]
    bb = 15.5
    st, sg, top = base(hw, hb, bb, v["base"])
    if fam == "geo":
        sg += [L(59.5, 66.4), L(63.6, 66.4), L(63.6, 62.4), L(60.6, 62.4), L(76, 37), L(69.4, 29.4), L(50, 29.4)]
    else:
        sg += _neck(top, bb, 67, v.get("collars", True))
        if fam == "crown":
            sg += [C(68.6, 57.6, 83, 51.4, 83.4, 41), C(83.8, 31.6, 75.4, 26, 67.6, 29),
                   C(61.4, 31.4, 55.6, 31.4, 50, 28.8)]
        elif fam == "cup":
            sg += [C(65, 55, 70.4, 46, 74.2, 35.4), C(75, 32.6, 74, 30.2, 70.8, 30),
                   C(63.8, 28.8, 56.8, 28.2, 50, 28.2)]
        elif fam == "vase":
            sg += [C(62.6, 56, 66.4, 45, 69, 35.4), C(69.8, 32.6, 69, 29.4, 65, 28.2),
                   C(60.6, 27, 55, 26.8, 50, 26.8)]
    cross = "M47.2,5.6 H52.8 V11 H58.2 V16.6 H52.8 V30 H47.2 V16.6 H41.8 V11 H47.2 Z"
    s.parts.append(("p", sym(st, sg)))
    s.parts.append(("p", cross))
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    if v["lines"] >= 2:
        s.lines.append("M22,49 Q50,55 78,49" if fam == "crown" else "M28,43 Q50,47.4 72,43")
    return s

def knight(v):
    s = Shape(); fam = v["N"]
    hw, hb = v["bw"]["N"], v["bh"]
    st, sg, top = base(hw, hb, 15, v["base"])
    s.parts.append(("p", sym(st, sg + [L(50, top)])))
    if fam == "geo":
        head = ("M31.6,82.6 L30.6,72 L37.4,63.8 L23.6,64.8 L17.6,58.6 L18.6,52.6 L33.6,38.4 L45.4,25.2 "
                "L49.6,20.6 L52,22 L52.6,27.4 L64,30.6 L73.6,40.4 L77.4,54 L76.4,68 L71.4,82.6 Z")
        eye = ("p", "M34.6,41.8 L42.8,38.2 L41.8,42.6 Z")
        mane = "M56,30.6 L66.6,35.6 L72,45"
    else:
        head = ("M31.6,82.6 C29.4,75.4 31.2,68.6 37.2,63.8 C33,65.2 27.8,65.8 23.8,64.6 "
                "C19.8,63.4 17.4,60.2 18,56.4 C18.4,53.6 20,51.4 22.4,49.4 "
                "C27.2,45.4 32.4,40.6 36.8,35.6 C40,32 42.8,28.4 45.2,25.4 L48.8,21.2 "
                "C49.8,20 51.2,20.4 51.4,21.8 L52.2,27.4 "
                "C61.6,28.6 71,35.2 75.2,45.6 C79,55 78.6,70 71.4,82.6 Z")
        eye = ("p", "M34.6,41.4 C36.4,38.2 40.4,37.2 42.8,38.8 C41.4,42 37.6,43 34.6,41.4 Z")
        mane = "M55.6,30.4 C63.4,33 69.4,39.6 71.6,48.6"
    s.parts.append(("p", head))
    s.fills += [eye, ("c", 22.8, 55.4, 1.35)]
    s.lines.append(mane)
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    return s

# ---------------------------------------------------------------- stout family (short cone bodies, crowns sit low)
def stout(kind, v):
    s = Shape(); fam = v[kind]
    hw, hb = v["bw"][kind], v["bh"]
    if fam == "geo":
        bbs = dict(P=15, R=19, B=14.6, Q=13.6, K=15)[kind]
        st, sg, top = base(hw, hb, bbs, v["base"])
        if kind == "P":
            sg += [L(58, 59.6), L(61, 59.6), L(61, 56.4), L(50, 56.4)]
            s.parts += [("p", sym(st, sg)), ("c", 50, 44.4, 11.6)]
        elif kind == "R":
            sg += [L(65.2, 47.4), L(69, 41), L(69, 24.6), L(61, 24.6), L(61, 31.8), L(54, 31.8), L(54, 24.6), L(50, 24.6)]
            s.parts.append(("p", sym(st, sg)))
        elif kind == "B":
            sg += [L(58.6, 66), L(62, 66), L(62, 63), L(60, 63), L(68, 47.4), L(50, 28.4)]
            s.parts += [("p", sym(st, sg)), ("c", 50, 24.8, 3.9)]
            s.marks.append("M62.4,40.4 L51.4,51.8")
        elif kind == "Q":
            sg += [L(61.6, 70), L(73.6, 50), L(80.4, 30.6), L(71.6, 37.6), L(65.4, 25), L(57.8, 36.2), L(50, 22)]
            s.parts.append(("p", sym(st, sg)))
            dia = lambda x, y, r: ("p", f"M{x},{y - r} L{x + r},{y} L{x},{y + r} L{x - r},{y} Z")
            s.parts += [dia(50, 21, 4.4), dia(65.4, 24.2, 4.2), dia(34.6, 24.2, 4.2), dia(80.4, 29.8, 4), dia(19.6, 29.8, 4)]
        elif kind == "K":
            sg += [L(64.4, 74), L(76.6, 52), L(76.6, 45.4), L(70.4, 39), L(50, 39)]
            s.parts.append(("p", sym(st, sg)))
            s.parts.append(("p", "M47.2,11.4 H52.8 V16.8 H58.2 V22.4 H52.8 V40 H47.2 V22.4 H41.8 V16.8 H47.2 Z"))
    elif kind == "P":
        st, sg, top = base(hw, hb, 16, v["base"])
        sg += [C(61.4, top - 1.6, 57.8, top - 10, 57.6, 59.2), L(60.4, 58.8), C(61.8, 58.7, 61.8, 55.7, 60.4, 55.6),
               L(57, 55.2), L(50, 54.2)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 43.4, v.get("pawn_r", 11.8))]
    elif kind == "R":
        st, sg, top = base(hw, hb, 19, v["base"])
        W, T, G0, G1, ND = 19.0, 24.6, 54.0, 61.0, 31.8   # merlons 46-54 / 61-69, notches 7 wide, 7 deep
        sg += [C(68.6, top - 3, 66.6, 64, 65.2, 47.4), C(65.2, 43.6, 50 + W, 42.6, 50 + W, 38.8)]
        if fam == "round":
            r = 2.4
            sg += [L(50 + W, T + r), Q(50 + W, T, 50 + W - r, T), L(G1 + r, T), Q(G1, T, G1, T + r),
                   L(G1, ND - r), Q(G1, ND, G1 - r, ND), L(G0 + r, ND), Q(G0, ND, G0, ND - r),
                   L(G0, T + r), Q(G0, T, G0 - r, T), L(50, T)]
        else:
            sg += [L(50 + W, T), L(G1, T), L(G1, ND), L(G0, ND), L(G0, T), L(50, T)]
        s.parts.append(("p", sym(st, sg)))
        if v["lines"] >= 2: s.lines.append(f"M{50 - W - 2},40.6 H{50 + W + 2}")
    elif kind == "B":
        st, sg, top = base(hw, hb, 14.6, v["base"])
        sg += [C(61.2, top - 2, 59.2, top - 9, 59.4, 66.4), L(61.6, 66), C(63, 65.9, 63, 62.9, 61.6, 62.8),
               L(60, 62.6), C(68, 58.6, 70.6, 50, 66.8, 42.2), C(63.8, 36.2, 57, 31.4, 50, 28.4)]
        s.parts += [("p", sym(st, sg)), ("c", 50, 24.6, 3.9)]
        if v.get("bishop_cut"):
            s.holes.append(("p", "M63,38.8 L65.6,42.4 L53.4,54.4 L50.4,51.2 Z"))
        else:
            s.marks.append("M62.4,40.4 L51.6,51.4")
    elif kind == "Q":
        st, sg, top = base(hw, hb, 13.6, v["base"])
        sg += [L(63, 76.4), C(65.4, 70.4, 70.6, 62.4, 72.4, 52.4)]
        if fam == "spikes4":
            sg += [L(78.6, 24.2), C(76, 30, 71.6, 36.8, 68.4, 36.8), C(65.6, 36.8, 62, 25, 59.8, 18.4),
                   C(57.6, 25.4, 54, 31.6, 50, 31.6)]
            s.parts.append(("p", sym(st, sg)))
            if v.get("spike_knobs"):
                s.parts += [("c", 78.4, 23.6, 3.3), ("c", 21.6, 23.6, 3.3), ("c", 59.8, 17.8, 3.4), ("c", 40.2, 17.8, 3.4)]
        elif fam == "lobes":
            sg += [C(76, 50.4, 82, 44, 81, 37), C(80.2, 30.6, 72.6, 29.8, 69.4, 35.6),
                   C(68.4, 28.4, 61.4, 24.6, 56.4, 29.4), C(55.2, 25.6, 52.4, 23.4, 50, 23.2)]
            s.parts += [("p", sym(st, sg)), ("c", 50, 20.4, 3.8)]
        else:  # balls5
            vy = 35.0 if v.get("fat") else 38.6       # valley depth; "fat" = chunkier spikes
            sg += [L(82, 31.6), C(79.4, 35, 75.8, vy, 72.8, vy), C(70.2, vy, 67.6, 30.6, 66, 25.6),
                   C(64.4, 30.2, 61, vy - 1.8, 58, vy - 1.8), C(54.8, vy - 1.8, 51.6, 27.4, 50, 22.4)]
            r = v.get("ball_r", 3.7)
            s.parts += [("p", sym(st, sg)), ("c", 50, 20.8, r), ("c", 66, 24.2, r * 0.97), ("c", 34, 24.2, r * 0.97),
                        ("c", 82, 30.6, r * 0.93), ("c", 18, 30.6, r * 0.93)]
        if v["lines"] >= 2: s.lines.append("M30,66.4 Q50,69.6 70,66.4")
    elif kind == "K":
        st, sg, top = base(hw, hb, 13.6, v["base"])
        if fam == "cup":
            sg += [L(63, 76.4), C(66, 68, 72, 56, 74.6, 46.4), L(76.4, 45.8), C(77.8, 45.6, 78, 41.8, 76.4, 41.2),
                   C(69.6, 37, 60, 35.2, 50, 35.2)]
        else:
            sg += [L(63, 76.4), C(68.6, 69.6, 82.4, 62.4, 82.6, 50), C(82.8, 40.4, 74.6, 35.4, 67, 38.6),
                   C(61, 41.2, 55.6, 40.8, 50, 37.4)]
        s.parts.append(("p", sym(st, sg)))
        s.parts.append(("p", "M47.2,11.4 H52.8 V16.8 H58.2 V22.4 H52.8 V39 H47.2 V22.4 H41.8 V16.8 H47.2 Z"))
        if v["lines"] >= 2: s.lines.append("M24,63.6 Q50,68 76,63.6" if fam != "cup" else "M30,62 Q50,65.6 70,62")
    if v["lines"] >= 1: s.lines.append(base_line(hw, hb))
    return s

PIECES = {"K": king, "Q": queen, "R": rook, "B": bishop, "N": knight, "P": pawn}

# ---------------------------------------------------------------- rendering
def mix(a, b, t):
    a, b = a.lstrip("#"), b.lstrip("#")
    return "#" + "".join(f"{round(int(a[k:k+2], 16) * (1 - t) + int(b[k:k+2], 16) * t):02X}" for k in (0, 2, 4))

def svg(v, color, kind):
    p = v["pal"][color]
    if v.get("form") == "stout" and kind != "N":
        sh = stout(kind, v)
    else:
        sh = PIECES[kind](v)
    sx, sy, dx = v["scale"].get(kind, (1, 1, 0))
    sh = sh.transform(sx, sy, dx)
    pid = f"{v['id']}{color}{kind}"
    # holes are cut out of the first (main) part with evenodd
    ds = [pd(x) for x in sh.parts]
    if sh.holes:
        ds[0] = ds[0] + " " + " ".join(pd(h) for h in sh.holes)
    paths = "".join(f'<path fill-rule="evenodd" d="{d}"/>' for d in ds)
    S, ol = v["stroke"], p["ol"]
    # Masks, not clipPaths: rsvg merges clipPath children into one path, so overlapping parts
    # (head on base, balls on spikes, cross on crown) would cancel out and show thin dark seams.
    def mask(mid, dx_=0.0, dy_=0.0):
        return (f'<mask id="{mid}" maskUnits="userSpaceOnUse" x="-20" y="-20" width="140" height="140">'
                f'<g fill="#fff" transform="translate({dx_:.2f} {dy_:.2f})">{paths}</g></mask>')
    defs = [mask(f"{pid}c")]
    shade = v["shade"]
    def shifted(dx_, dy_, fill):
        return f'<g transform="translate({dx_:.2f} {dy_:.2f})" fill="{fill}">{paths}</g>'
    if shade == "flat":
        body = f'<rect width="100" height="100" fill="{p["mid"]}"/>'
    elif shade in ("band", "soft", "bevel"):
        w = v["shade_w"]; hi = v.get("hi_w", 0) * p.get("hi_k", 1.0)
        dyf = 0.6 if shade == "bevel" else 0.0
        if shade == "soft":
            n = 8
            steps = [w * (k + 1) / n for k in range(n)]
            tones = [mix(p["mid"], p["dark"], ((n - k) / n) ** 1.5) for k in range(n)]
            inner = f'<rect width="100" height="100" fill="{tones[0]}"/>'
            for k, d_ in enumerate(steps):
                inner += shifted(-d_, 0, tones[k + 1] if k + 1 < n else p["mid"])
        else:
            inner = f'<rect width="100" height="100" fill="{p["dark"]}"/>'
            if v.get("band_mid"):  # a two-step band: dark edge, then a half tone
                inner += shifted(-w * 0.45, -w * 0.45 * dyf, mix(p["mid"], p["dark"], 0.5))
            inner += shifted(-w, -w * dyf, p["mid"])
        if hi:
            # light from the left: full light at the edge, then a half tone, then the body
            defs += [mask(f"{pid}h", hi * 0.5, hi * 0.5 * dyf), mask(f"{pid}r", hi, hi * dyf)]
            body = (f'<rect width="100" height="100" fill="{p["hi"]}"/>'
                    f'<g mask="url(#{pid}h)"><rect width="100" height="100" fill="{mix(p["hi"], p["mid"], 0.5)}"/></g>'
                    f'<g mask="url(#{pid}r)">{inner}</g>')
        else:
            body = inner
    elif shade == "split":
        cx = 50 + (sh_cx(kind)) * sx
        body = (f'<rect width="100" height="100" fill="{p["mid"]}"/>'
                f'<rect x="{cx}" width="{100 - cx}" height="100" fill="{p["dark"]}"/>')
    elif shade == "grad":
        xs_ = [float(n) for d in ds for n in re.findall(r"(-?\d+(?:\.\d+)?),", d)]
        x0, x1 = min(xs_), max(xs_)
        defs.append(f'<linearGradient id="{pid}g" x1="{x0:.1f}" x2="{x1:.1f}" y1="0" y2="0" gradientUnits="userSpaceOnUse">'
                    f'<stop offset="0" stop-color="{p["hi"]}"/><stop offset="0.42" stop-color="{p["mid"]}"/>'
                    f'<stop offset="0.78" stop-color="{mix(p["mid"], p["dark"], 0.55)}"/>'
                    f'<stop offset="1" stop-color="{p["dark"]}"/></linearGradient>')
        body = f'<rect width="100" height="100" fill="url(#{pid}g)"/>'
    lw, lop = v.get("line_w", 1.6), p.get("lop", 0.85)
    lines = "".join(f'<path d="{d}" fill="none" stroke="{ol}" stroke-opacity="{lop}" stroke-width="{lw}" '
                    f'stroke-linecap="round"/>' for d in sh.lines)
    marks = "".join(f'<path d="{d}" fill="none" stroke="{ol}" stroke-width="{v.get("slit_w", 2.6)}" '
                    f'stroke-linecap="round"/>' for d in sh.marks)
    fills = "".join(f'<path d="{pd(x)}" fill="{p.get("eye", ol)}"/>' for x in sh.fills)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100">'
            f'<defs>{"".join(defs)}</defs><g stroke-linejoin="round">'
            f'<g fill="{ol}" stroke="{ol}" stroke-width="{2 * S}">{paths}</g>'
            f'<g mask="url(#{pid}c)">{body}{lines}</g>{marks}{fills}</g></svg>')

def sh_cx(kind):
    return {"N": 6}.get(kind, 0)

# ---------------------------------------------------------------- palettes
INK = "#1C1C1C"
PAL_PURE = {"w": dict(hi="#FFFFFF", mid="#FFFFFF", dark="#C8C8C8", ol=INK),
            "b": dict(hi="#858585", mid="#464646", dark="#1F1F1F", ol="#111111", lop=0.95, hi_k=1.6)}
PAL_PURE_HI = {"w": dict(hi="#FFFFFF", mid="#F6F6F6", dark="#CDCDCD", ol=INK),
               "b": dict(hi="#888888", mid="#484848", dark="#222222", ol="#111111", lop=0.95, hi_k=1.6)}
PAL_SOFT = {"w": dict(hi="#FFFFFF", mid="#F8F8F8", dark="#D2D2D2", ol="#4A4A4A", lop=0.7),
            "b": dict(hi="#828282", mid="#4C4C4C", dark="#282828", ol="#1E1E1E", lop=0.9, hi_k=1.6)}
PAL_CONTRAST = {"w": dict(hi="#FFFFFF", mid="#FFFFFF", dark="#B4B4B4", ol="#101010"),
                "b": dict(hi="#707070", mid="#2E2E2E", dark="#111111", ol="#000000", eye="#000000", lop=1, hi_k=1.6)}
PAL_GRAD = {"w": dict(hi="#FFFFFF", mid="#FFFFFF", dark="#C4C4C4", ol=INK),
            "b": dict(hi="#8A8A8A", mid="#474747", dark="#1C1C1C", ol="#111111", lop=0.95)}

# ---------------------------------------------------------------- the ten variants
STOUT_BW = dict(K=26, Q=26, R=24, B=21.5, N=23.5, P=20)
TALL_BW = dict(K=27, Q=27, R=24, B=22, N=24, P=19)
KN_TALL = (0.97, 1.06, 0)   # the knight is drawn in stout coordinates; trophy sets stretch it a little
COMMON = dict(form="stout", bh=8.6, base="slab", lines=1, collars=True, stroke=3.0, line_w=1.6,
              K="crown", Q="balls5", R="flare", B="mitre", N="stout", P="collar",
              bw=STOUT_BW, scale={}, pal=PAL_PURE, shade="band", shade_w=5.5, hi_w=2.0)

def V(**kw):
    d = dict(COMMON); d.update(kw); return d

VARIANTS = [
    ("01-stout", "Stout", "Balanced weight: low broad crown king, 5-ball queen, cone bodies. One crisp shadow band on the right edge.",
     V()),
    ("02-stout-soft", "Stout soft", "Same shapes with a soft graded right shadow and a lighter grey outline. No inner lines.",
     V(shade="soft", shade_w=12, pal=PAL_SOFT, stroke=2.6, lines=0)),
    ("03-classic-line", "Classic line", "Tall vase king, 4-spike queen, and thin interior lines.",
     V(form="trophy", bw=TALL_BW, K="vase", Q="spikes4", R="tower", P="plain", lines=2, collars=False, bh=8.0,
       queen_band=False, scale=dict(N=KN_TALL), shade="band", shade_w=5, hi_w=2, band_mid=True)),
    ("04-flat", "Flat", "No shading at all: flat white and flat black with a bold outline. The lowest visual load.",
     V(shade="flat", stroke=3.4, lines=1)),
    ("05-round", "Round", "A soft family: chunky ball queen, rounded battlements, bigger pawn head, smooth left-to-right gradient.",
     V(fat=True, ball_r=4.0, R="round", pawn_r=12.6, shade="grad", pal=PAL_GRAD, stroke=2.8, lines=0)),
    ("06-bevel", "Bevel", "A 3D feel: a light rim on the top-left edges, shade on the bottom-right, stepped bases, grey outline.",
     V(base="step", bh=9.6, shade="bevel", shade_w=6, hi_w=2.6, band_mid=True, pal=PAL_SOFT, stroke=2.6, lines=0)),
    ("07-cup-king", "Cup king", "Different crowns: a straight-sided cup king with a lip and a 4-point knobbed queen on flared bases.",
     V(K="cup", Q="spikes4", spike_knobs=True, base="flare", bh=10, lines=0, shade="band", shade_w=5, hi_w=2, band_mid=True)),
    ("08-geometric", "Geometric", "Straight-edged, faceted shapes with diamond-tipped queen, each split into a light left and a shaded right half.",
     V(K="geo", Q="geo", R="geo", B="geo", N="geo", P="geo", base="geo", shade="split", lines=0, collars=False,
       pal={"w": dict(hi="#FFFFFF", mid="#FFFFFF", dark="#D6D6D6", ol=INK),
            "b": dict(hi="#666666", mid="#5A5A5A", dark="#2C2C2C", ol="#111111")})),
    ("09-tall-crown", "Tall crown", "The crown king and ball queen on taller trophy bodies, a clearer height ladder, thinner outline.",
     V(form="trophy", bw=TALL_BW, scale=dict(N=KN_TALL), stroke=2.4, line_w=1.3, shade="soft", shade_w=11, hi_w=1.6,
       pal=PAL_PURE_HI, lines=1)),
    ("10-contrast", "High contrast", "Near-black blacks and pure whites with a strong band and a cut-out bishop slit. Best at small sizes.",
     V(pal=PAL_CONTRAST, stroke=3.2, shade="band", shade_w=6, hi_w=2.4, lines=1, bishop_cut=True)),
]

if __name__ == "__main__":
    for vid, name, blurb, v in VARIANTS:
        v = dict(v); v["id"] = "v" + vid[:2]
        d = os.path.join(OUT, vid)
        os.makedirs(d, exist_ok=True)
        for c in "wb":
            for k in PIECES:
                with open(os.path.join(d, f"{c}{k}.svg"), "w") as fh:
                    fh.write(svg(v, c, k) + "\n")
    print("ok", len(VARIANTS))
