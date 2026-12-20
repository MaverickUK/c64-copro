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
    5: ("panel", (WHITE, CYAN), (CYAN, DGREY)),          # exit switch
}
DOOR = ("door", (LGREY, YELLOW), (GREY, ORANGE))


def tile_style(tile):
    if 0x40 <= tile < 0x60:
        return DOOR
    return WALLS.get(tile, WALLS[1])


# Light: level 0 is lit by the muzzle flash, 1 is normal, 2 and 3 are
# fogged (further away), each a step along these ramps. Fog goes towards
# dark grey (the ceiling), the flash towards warm white.
FOG = {WHITE: LGREY, LGREY: GREY, GREY: DGREY, DGREY: DGREY, BLACK: DGREY,
       LBLUE: BLUE, BLUE: DGREY, CYAN: LBLUE, LGREEN: GREEN, GREEN: DGREY,
       YELLOW: ORANGE, ORANGE: BROWN, BROWN: DGREY, RED: BROWN, LRED: RED,
       PURPLE: DGREY}
LIGHT = {WHITE: WHITE, LGREY: WHITE, GREY: LGREY, DGREY: GREY, BLACK: BLACK,
         LBLUE: CYAN, BLUE: LBLUE, CYAN: WHITE, LGREEN: WHITE, GREEN: LGREEN,
         YELLOW: WHITE, ORANGE: YELLOW, BROWN: ORANGE, RED: LRED, LRED: YELLOW,
         PURPLE: LRED}


def lit_level(c, level):
    if level == 0:
        return LIGHT[c]
    for _ in range(level - 1):
        c = FOG[c]
    return c


STYLES = list(WALLS.values()) + [DOOR]
tex_page, style_of, fog_col = [], [], []
for b in range(256):
    style = tile_style(b & 0x7F)
    tex_page.append((TEX_BASE >> 8) + 8 * [t[0] for t in TEXTURES].index(style[0]))
    style_of.append((STYLES.index(style) * 2 + (b >> 7)) * 4)
for style in STYLES:
    for main, shade in (style[1], style[2]):
        for level in range(4):
            fog_col.append(lit_level(main, level) << 4 | lit_level(shade, level))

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
# The coprocessor draws the enemy sprites (core/copro_core.c). The C64 only
# needs how wide one is on screen for its hit test: a cyborg is 0.75 of a
# wall tall (at most 84 pixels, the height of two expanded sprites) and
# 0.55 as wide as it is tall.


def spr_hit(h2):
    fh = min(84, 0.75 * 4 * h2)
    return min(255, round(0.55 * fh / 2) + 2)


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
    "X": ["101", "101", "010", "101", "101"],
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


# ---------------------------------------------------------------------- gun
# The player's blaster (original placeholder art): two multicolour sprites
# side by side, Y-expanded, so each pixel is 2x2 on screen and the gun is
# 48x42. "." clear, "L" light grey ($D025), "M" the sprite colour (light
# blue, yellow while firing), "B" black ($D026).
def mirror(left_halves):
    return [h + h[::-1] for h in left_halves.split()]


# Left halves; the right half is the mirror image. A twin-rail blaster
# seen from behind: rails at the top with an energy channel between them,
# angular shroud, glowing cells ("M") along the body.
GUN = mirror("""
............
............
............
......BB....
......BLB...
......BLB...
.....BBLBBBB
.....BLLBMMM
.....BLLBBBB
....BBLLLLLL
....BLLBBBBB
...BBLBMBMBM
...BLLBBBBBB
..BBLLLLLLLL
..BLLLBBBBBB
.BBLLBMMMMMM
.BLLLBMMMMMM
.BLLLBBBBBBB
BBLLLLLLLLLL
BLLBBBBBBBBB
BLLLLLLLLLLL
""")

FLASH = mirror("""
.....M..M...
......MM....
.....MMMM...
......MM....
............
""")


def gun_frames():
    """Idle; firing (kicked down 2, flash above the rails, the cells
    yellow then); recoil (down 1)."""
    def down(rows, n):
        return ["." * 24] * n + rows[:21 - n]
    fire = down(GUN, 2)
    for y, r in enumerate(FLASH):
        fire[y] = "".join(f if f != "." else g for f, g in zip(r, fire[y]))
    frames = [GUN, fire, down(GUN, 1)]
    out = []
    for f in frames:
        for half in (0, 12):
            spr = []
            for row in f:
                for b in range(3):
                    v = 0
                    for x in range(4):
                        v = v << 2 | ".LMB".index(row[half + b * 4 + x])
                    spr.append(v)
            out += spr + [0]
    return out


# -------------------------------------------------------------------- sound
# SID frequencies (PAL) for note values 1-95: value = octave * 12 + semitone,
# C = 0. The tune is original: A minor, 8 bars of 16 steps.
PAL_CLOCK = 985248
NAMES = {"C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5, "F#": 6, "G": 7,
         "G#": 8, "A": 9, "A#": 10, "B": 11}


def note_value(n):
    return int(n[-1]) * 12 + NAMES[n[:-1]]


def sid_freq(v):
    hz = 440 * 2 ** ((v - note_value("A4")) / 12)
    return min(0xFFFF, round(hz * 16777216 / PAL_CLOCK))


def bass_bar(root, last=None):
    """Driving 16ths: root, root, rest, root, octave up, rest, root, rest,
    twice; 'last' replaces the final step (a lead-in to the next bar)."""
    r, o = root, root[:-1] + str(int(root[-1]) + 1)
    bar = [r, r, ".", r, o, ".", r, "."] * 2
    if last:
        bar[14] = last
    return bar


LEAD = """
A4 - - - C5 - - - E5 - - - D5 - C5 -
B4 - - - G4 - - - B4 - - - . . . .
A4 - - - C5 - - - F5 - - - E5 - D5 -
E5 - - - - - - - G#4 - - - . . . .
A5 - - - G5 - - - E5 - - - D5 - E5 -
C5 - - - B4 - - - G4 - - - B4 - - -
A4 - - - C5 - - - D5 - - - E5 - F5 -
E5 - - - - - - - - - - - . . . .
""".split()

BASS = (bass_bar("A2") + bass_bar("G2") + bass_bar("F2") + bass_bar("E2", "G#2")
        + bass_bar("A2") + bass_bar("G2") + bass_bar("F2") + bass_bar("E2", "G#2"))


def stream(steps):
    """0 hold, $80 rest, else a note value; $ff loops."""
    out = []
    for x in steps:
        out.append(0 if x == "-" else 0x80 if x == "." else note_value(x))
    return out + [0xFF]


def sound_inc():
    assert len(LEAD) == len(BASS) == 128
    f = [sid_freq(v) for v in range(96)]
    s = byte_lines("freq_lo", [x & 255 for x in f], "SID frequency by note value")
    s += byte_lines("freq_hi", [x >> 8 for x in f])
    s += byte_lines("mus_bass", stream(BASS), "voice 1")
    s += byte_lines("mus_lead", stream(LEAD), "voice 2")
    return s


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
    t += byte_lines("style_of", style_of, "tile | side << 7 -> its row of fog_col (x 4)")
    t += byte_lines("fog_col", fog_col, "screen RAM colours by style, side and light level")
    t += byte_lines("slot_lo", [(s * 32) & 255 for s in range(64)], "texture column offset")
    t += byte_lines("slot_hi", [(s * 32) >> 8 for s in range(64)])
    t += byte_lines("hud_font", hud_font(), "64 glyphs by screen code")
    t += byte_lines("ff_column", [0xFF] * 32, "clears rows to ceiling/floor")
    t += byte_lines("spr_hit", [spr_hit(h) for h in range(MAXH2 + 1)], "half width on screen, by h2")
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

    g = head + byte_lines("gun_frames", gun_frames(), "3 frames x (left, right) sprites")
    open(os.path.join(d, "gun.inc"), "w").write("\n".join(g) + "\n")

    m = head + sound_inc()
    open(os.path.join(d, "sound.inc"), "w").write("\n".join(m) + "\n")



if __name__ == "__main__":
    main()
