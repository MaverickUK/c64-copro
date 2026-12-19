#!/usr/bin/env python3
"""Generate the raycaster's tables, textures and sprites as 64tass source.

The view is a multicolour bitmap: 160 x 200 pixels, 40 columns of one byte
(4 pixels) each. The 3D view uses rows 0-191 in 96 "row pairs" (each byte is
written twice, so a texel is at least 2 pixels high); the horizon is between
row pairs 47 and 48, on a character boundary, so colour RAM can be the
ceiling colour above and the floor colour below. Row 24 of characters is
left for a status bar.

    bit pair 00  $d021, black: mortar, seams
    bit pair 01  screen RAM high nibble: the texture's main colour
    bit pair 10  screen RAM low nibble: its shade
    bit pair 11  colour RAM: ceiling (rows 0-11) or floor (rows 12-23)

Each texture is 32 x 32 texels and is stored as 64 pre-packed columns of 32
bytes: column u | d << 5 holds texel u in its left two pixels and texel
u + d in its right two, which is what the coprocessor's per-column texture
coordinate selects. One byte per texel row, so drawing a row pair is a
table lookup for the texel row and one load.

Walls are symmetric about the horizon, so the C64 draws row pairs 47 - i
and 48 + i together: the bottom one has texel row 31 - v, read from a
vertically flipped copy of the texture with the same index. Only the top
half needs texel-row tables.

Outputs (next to the first argument, tables.inc):
    tables.inc    small tables, included with the code
    textures.inc  three textures ($2800)
    high.inc      the flipped textures ($e000) and texel rows for row
                  pairs 32-46 ($f800); loaded at $a000 and copied up
    rowt_lo.inc   texel-row tables for row pairs 0-31 ($c000)
    rowt_47.inc   row pair 47 ($7f40)
    sprites.inc   enemy sprite frames ($4400, copied to $8400)
"""
import math
import os
import sys

ROWPAIRS = 96
HORIZON = 48                  # first row pair below the horizon
MAXH2 = 127                   # half wall height in row pairs, as stored
KH = 60                       # projection: h2 = KH / distance in tiles
TEX = 32


def byte_lines(label, data, comment=""):
    out = [f"{label}{'  ; ' + comment if comment else ''}" if label else
           (f"; {comment}" if comment else "")]
    for i in range(0, len(data), 16):
        out.append("        .byte " + ",".join(f"${b & 255:02x}" for b in data[i:i + 16]))
    return out


def h2_for(tiles):
    return MAXH2 if tiles <= 0 else min(MAXH2, round(KH / tiles))


# ------------------------------------------------------------------ textures
# Original art for a new theme. Values: 0 black, 1 main colour, 2 shade.

def stone(x, y):
    """Staggered blocks with black mortar and a shaded lower right edge."""
    row = y // 8
    bx = (x + (8 if row % 2 else 0)) % 16
    if y % 8 == 0 or bx == 0:
        return 0
    if y % 8 == 7 or bx == 15:
        return 2
    return 2 if (x * 7 + y * 13) % 23 == 0 else 1


def panel(x, y):
    """Riveted hull plates, two to a tile, with a vent on the lower one."""
    py = y % 16
    if x == 0 or py == 0:
        return 0
    if x == 31 or py == 15:
        return 2
    if (x in (3, 28)) and py in (3, 12):
        return 0                                   # rivets
    if y >= 16 and 8 <= x <= 23 and 5 <= py <= 10:
        return 0 if py % 2 else 2                  # vent slots
    return 1


def door(x, y):
    """Sliding door: framed panel with a hazard band and a window."""
    if x in (0, 31) or y in (0, 31):
        return 0
    if x in (1, 30) or y in (1, 30):
        return 2
    if 13 <= y <= 18:
        return 0 if (x + y) % 6 < 3 else 2         # hazard stripes
    if 5 <= y <= 9 and 10 <= x <= 21:
        return 0                                   # window
    return 1


TEXTURES = [("stone", stone), ("panel", panel), ("door", door)]
TEX_BASE = 0x2800                                  # 2 KB each


def packed(tex, flip=False):
    out = []
    for slot in range(64):
        u, d = slot & 31, slot >> 5
        u2 = (u + d) & 31
        for v in range(TEX):
            w = TEX - 1 - v if flip else v
            a, b = tex(u, w), tex(u2, w)
            out.append(a << 6 | a << 4 | b << 2 | b)
    return out


# Map tile -> texture and screen-RAM colours (main << 4 | shade), lit side
# (X faces) and dark side (Y faces). The C64 looks these up with the tile
# byte the coprocessor returns (tile | side << 7).
BLACK, WHITE, RED, CYAN, PURPLE, GREEN, BLUE, YELLOW = range(8)
ORANGE, BROWN, LRED, DGREY, GREY, LGREEN, LBLUE, LGREY = range(8, 16)
WALLS = {
    1: ("stone", (LBLUE, BLUE), (BLUE, DGREY)),
    2: ("panel", (LGREY, GREY), (GREY, DGREY)),
    3: ("stone", (ORANGE, BROWN), (BROWN, RED)),
    4: ("panel", (LGREEN, GREEN), (GREEN, DGREY)),
}
DOOR = ("door", (LGREY, YELLOW), (GREY, ORANGE))


def tile_style(tile):
    if 0x40 <= tile < 0x60:
        return DOOR
    return WALLS.get(tile, WALLS[1])


tex_page, scr_col = [], []
for b in range(256):
    name, lit, dark = tile_style(b & 0x7F)
    main, shade = dark if b & 0x80 else lit
    tex_page.append((TEX_BASE >> 8) + 8 * [t[0] for t in TEXTURES].index(name))
    scr_col.append(main << 4 | shade)

# ---------------------------------------------------------- texel row tables
# rowt[r][h2]: texel row (0-31) shown on row pair r when the wall's half
# height is h2 row pairs. The wall covers [48 - h2, 48 + h2); outside it the
# entry is 0, so clearing with the all-$ff column can use the same code.


def rowt(r):
    out = []
    for h in range(MAXH2 + 1):
        top = HORIZON - h
        if h and top <= r < HORIZON + h:
            out.append(min(TEX - 1, int((r + 0.5 - top) * TEX / (2 * h))))
        else:
            out.append(0)
    return out


# ------------------------------------------------------------------ sprites
# Enemy: a cyborg, original placeholder art, drawn procedurally at seven
# heights as multicolour sprites (12 pixels wide; 01 armour = $d025,
# 10 accent = the sprite's own colour, which shows its state, 11 black =
# $d026). A cyborg is two sprites stacked, so it can be up to 42 rows tall,
# or 84 with the VIC's expansion. It stands on the floor: 0.75 of a wall.
# Sprite slots: see sprite_frames().
CYB_HEIGHT = 0.75
WALK_SLOT = 1 + 2 * 7                              # first walking frame

def shape(u, v, pose=0):
    au = abs(u)
    if v < 0.15 and au < 0.32:                       # head
        if 0.05 < v < 0.10:
            return 2                                 # visor
        return 1
    if 0.15 <= v < 0.185 and au < 0.17:
        return 3                                     # neck
    if 0.185 <= v < 0.50 and au < 0.62 - (v - 0.185) * 0.55:   # torso
        if v < 0.25 and au > 0.34:
            return 2                                 # shoulder pads
        if au < 0.17 and 0.27 < v < 0.35:
            return 2                                 # power core
        return 1
    if 0.20 <= v < 0.50 and 0.66 < au < 1.0:         # arms, black elbows
        return 3 if 0.33 < v < 0.36 else 1
    if u > 0.66 and 0.50 <= v < 0.58:                # arm cannon
        return 2
    if u < -0.66 and 0.50 <= v < 0.55:
        return 3                                     # hand
    if 0.50 <= v < 0.56 and au < 0.50:
        return 3                                     # belt
    # Legs. Walking (pose 1: left leg lifted, pose 2: right): the lifted
    # leg is bent, so it ends higher and its knee light rides up with it.
    lift = 0.07 if (pose == 1 and u < 0) or (pose == 2 and u > 0) else 0.0
    if 0.56 <= v < 0.95 - lift and 0.17 < au < 0.50:
        return 2 if 0.72 - lift < v < 0.76 - lift else 1
    if 0.95 - lift <= v <= 1.0 - lift and 0.17 < au < 0.60:
        return 3                                     # boots
    return 0


def figure(h, w, pose=0):
    return [[shape((x + 0.5) / w * 2 - 1, (y + 0.5) / h, pose) for x in range(w)]
            for y in range(h)]


FIGS = [10, 14, 19, 24, 30, 36, 42]
def width(h):
    return max(3, min(12, round(h * 12 / 42)))



def mc_rows(rows, w):
    """Rows of pixel values -> 3 bytes each, figure centred in 12 pixels."""
    out = []
    x0 = (12 - w) // 2
    for r in rows:
        bits = 0
        for x in range(12):
            p = r[x - x0] if x0 <= x < x0 + w else 0
            bits = bits << 2 | p
        out += [bits >> 16, bits >> 8 & 255, bits & 255]
    return out


def sprite_frames():
    """Slot 0 blank; per figure f: 1 + 2f top, 2 + 2f bottom standing;
    then 15 + 2f and 16 + 2f the bottom with the left or right leg lifted.
    Only the legs move, and they are always in the bottom sprite."""
    def halves(g, w):
        bottom = g[-21:]
        top = g[:-21] if len(g) > 21 else []
        blank = [[0] * w]
        return (mc_rows(blank * (21 - len(top)) + top, w) + [0],
                mc_rows(blank * (21 - len(bottom)) + bottom, w) + [0])
    data = [0] * 64
    walk = []
    for h in FIGS:
        w = width(h)
        top, bottom = halves(figure(h, w), w)
        data += top + bottom
        for pose in (1, 2):
            walk += halves(figure(h, w, pose), w)[1]
    return data + walk


def pick(h2):
    """Figure, expansion, half sprite width, half figure width for hits,
    Y of the bottom sprite (its last row on the floor line) and of the top."""
    fh = CYB_HEIGHT * 4 * h2                       # the wall is 4 * h2 pixels
    if fh < 7:
        return 0xFF, 0, 0, 0, 0, 0
    if fh <= 42:
        f = min(range(len(FIGS)), key=lambda i: abs(FIGS[i] - fh))
        e = 0
    else:
        f = min(range(len(FIGS)), key=lambda i: abs(FIGS[i] - min(42, fh / 2)))
        e = 1
    m = 2 if e else 1
    floor = 51 + 2 * HORIZON + 2 * min(h2, 56)     # raster of the floor line
    by = floor - 21 * m
    return f, e, 12 * m, width(FIGS[f]) * m + 2, by, by - 21 * m


# ---------------------------------------------------------------- HUD font
# 3 x 5 glyphs for the status bar in character row 24, one per 4 x 8 cell,
# drawn with bit pair 01 (screen RAM colour) on black. Indexed by screen code.
FONT = {
    "A": ["010", "101", "111", "101", "101"], "B": ["110", "101", "110", "101", "110"],
    "C": ["011", "100", "100", "100", "011"], "D": ["110", "101", "101", "101", "110"],
    "E": ["111", "100", "110", "100", "111"], "F": ["111", "100", "110", "100", "100"],
    "G": ["011", "100", "101", "101", "011"], "H": ["101", "101", "111", "101", "101"],
    "I": ["111", "010", "010", "010", "111"], "L": ["100", "100", "100", "100", "111"],
    "M": ["101", "111", "111", "101", "101"], "N": ["110", "101", "101", "101", "101"],
    "O": ["010", "101", "101", "101", "010"], "P": ["110", "101", "110", "100", "100"],
    "R": ["110", "101", "110", "101", "101"], "S": ["011", "100", "010", "001", "110"],
    "T": ["111", "010", "010", "010", "010"], "U": ["101", "101", "101", "101", "111"],
    "Y": ["101", "101", "010", "010", "010"], "Z": ["111", "001", "010", "100", "111"],
    "0": ["111", "101", "101", "101", "111"], "1": ["010", "110", "010", "010", "111"],
    "2": ["110", "001", "010", "100", "111"], "3": ["110", "001", "010", "001", "110"],
    "4": ["101", "101", "111", "001", "001"], "5": ["111", "100", "110", "001", "110"],
    "6": ["011", "100", "110", "101", "010"], "7": ["111", "001", "010", "010", "010"],
    "8": ["010", "101", "010", "101", "010"], "9": ["010", "101", "011", "001", "110"],
    "-": ["000", "000", "111", "000", "000"], "!": ["010", "010", "010", "000", "010"],
}


def screen_code(ch):
    o = ord(ch)
    return o - 64 if 65 <= o <= 90 else o


def hud_font():
    out = [0] * (64 * 8)
    for ch, rows in FONT.items():
        base = screen_code(ch) * 8
        for y, row in enumerate(rows):
            b = 0
            for x, bit in enumerate(row):
                if bit == "1":
                    b |= 1 << (6 - 2 * x)              # bit pair 01
            out[base + 2 + y] = b                      # rows 2-6 of the cell
    return out


# -------------------------------------------------------------------- write
def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "tables.inc"
    d = os.path.dirname(out) or "."
    head = ["; generated by gen_tables.py - do not edit"]

    t = head[:]
    # Distance (8.8 tiles) -> h2, in two ranges so near walls stay precise.
    t += byte_lines("near_tab", [h2_for(i / 64) for i in range(256)], "h2 for distance >> 2")
    t += byte_lines("far_tab", [h2_for(i / 16) for i in range(256)], "h2 for distance >> 4")
    t += byte_lines("cos_tab", [round(127 * math.cos(2 * math.pi * i / 256)) for i in range(256)])
    t += byte_lines("tex_page", tex_page, "texture page by tile | side << 7")
    t += byte_lines("scr_col", scr_col, "screen RAM colours by tile | side << 7")
    t += byte_lines("slot_lo", [(s * 32) & 255 for s in range(64)], "texture column offset")
    t += byte_lines("slot_hi", [(s * 32) >> 8 for s in range(64)])
    t += byte_lines("hud_font", hud_font(), "64 glyphs by screen code")
    t += byte_lines("ff_column", [0xFF] * 32, "clears rows to ceiling/floor")
    picks = [pick(h) for h in range(MAXH2 + 1)]
    for i, name in enumerate(("spr_frame", "spr_exp", "spr_hw", "spr_hit", "spr_by", "spr_ty")):
        t += byte_lines(name, [p[i] for p in picks], "by h2")
    open(out, "w").write("\n".join(t) + "\n")

    x = head[:]
    for name, fn in TEXTURES:
        x += byte_lines(f"tex_{name}", packed(fn), "64 packed columns x 32 rows")
    open(os.path.join(d, "textures.inc"), "w").write("\n".join(x) + "\n")

    for fname, rows in (("rowt_lo.inc", range(0, 32)), ("rowt_47.inc", range(47, 48))):
        r = head[:]
        for i in rows:
            r += byte_lines("", rowt(i), f"row pair {i}")
        open(os.path.join(d, fname), "w").write("\n".join(r) + "\n")

    h = head[:]
    for name, fn in TEXTURES:
        h += byte_lines(f"flip_{name}", packed(fn, flip=True), "flipped: rows 31-0")
    for i in range(32, 47):
        h += byte_lines("", rowt(i), f"row pair {i}")
    open(os.path.join(d, "high.inc"), "w").write("\n".join(h) + "\n")

    s = head + byte_lines("sprite_frames", sprite_frames(), f"blank + {len(FIGS)} cyborgs x 2, heights {FIGS}")
    open(os.path.join(d, "sprites.inc"), "w").write("\n".join(s) + "\n")


if __name__ == "__main__":
    main()
