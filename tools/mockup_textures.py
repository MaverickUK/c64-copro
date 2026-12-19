#!/usr/bin/env python3
"""Mockups of the texture approaches, drawn under the C64's real limits.

  flat      what the engine draws now: 40 columns, plain lit/dark walls
  pattern   texture pieces as ECM characters: 40 columns, each 8x8 cell
            shows an unscaled 8x8 piece of a 2-colour texture; the piece is
            chosen from where the ray hit and how tall the wall is
  bitmap    multicolour bitmap: 80 rays, 4-pixel-wide texels, the texture
            scaled per pixel row; each 4x8 cell limited to the background
            colour plus 3 others, as on the real chip

usage: tools/mockup_textures.py PALETTE.vpl OUT.png
"""
import math
import re
import sys

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, __file__.rsplit("/", 2)[0] + "/c64")

PAL = [tuple(int(x, 16) for x in l.split()[:3])
       for l in open(sys.argv[1]) if re.match(r"^[0-9A-Fa-f]{2} [0-9A-Fa-f]{2} [0-9A-Fa-f]{2}", l)][:16]
BLACK, WHITE, RED, CYAN, PURPLE, GREEN, BLUE, YELLOW, ORANGE, BROWN, LRED, DGREY, GREY, LGREEN, LBLUE, LGREY = range(16)
CEIL, FLOOR, LIT, DARK = DGREY, GREY, LBLUE, BLUE

MAP = """
1111111111111111
1000000010000001
1000000010000001
10022000A0030301
1002200010000001
1000000010000031
111B111111000001
100000000111C111
1000000000000001
1004004001000001
1000000001022201
1004004001020001
1000000001020201
111D1111E1000201
1000000100000001
1111111111111111
""".split()
DOORS_X = "A"          # doors crossed east-west (face on the X middle)


def tile(x, y):
    if not (0 <= x < 16 and 0 <= y < 16):
        return "1"
    return MAP[y][x]


def cast(px, py, ang, n):
    """Per ray: distance, side, tile, texture u (0-1). Doors closed."""
    dx, dy = math.cos(ang), math.sin(ang)
    plx, ply = -dy * 0.66, dx * 0.66
    out = []
    for c in range(n):
        cam = 2 * (c + 0.5) / n - 1
        rx, ry = dx + plx * cam, dy + ply * cam
        mx, my = int(px), int(py)
        ddx = abs(1 / rx) if rx else 1e30
        ddy = abs(1 / ry) if ry else 1e30
        sx, sdx = (-1, (px - mx) * ddx) if rx < 0 else (1, (mx + 1 - px) * ddx)
        sy, sdy = (-1, (py - my) * ddy) if ry < 0 else (1, (my + 1 - py) * ddy)
        while True:
            if sdx < sdy:
                tin, sdx, mx, side = sdx, sdx + ddx, mx + sx, 0
            else:
                tin, sdy, my, side = sdy, sdy + ddy, my + sy, 1
            t = tile(mx, my)
            if t == "0":
                continue
            if t.isdigit():
                d = tin
                u = (py + d * ry) % 1 if side == 0 else (px + d * rx) % 1
                out.append((d, side, t, u))
                break
            xface = t in DOORS_X                    # door: plane through the middle
            tmid = (mx + 0.5 - px) / rx if xface else (my + 0.5 - py) / ry
            if tin <= tmid < min(sdx, sdy):
                u = (py + tmid * ry) % 1 if xface else (px + tmid * rx) % 1
                out.append((tmid, 0 if xface else 1, "D", u))
                break
    return out


def halfh(d):
    return min(100, round(110 / max(d, 1e-3)))


# ---------------------------------------------------------------- textures
# Original placeholder art: staggered stone blocks, and a panelled door.
def stone(x, y):
    """32x32. 0 block, 1 mortar, 2 highlight, 3 shadow."""
    row = y // 8
    off = 8 if row % 2 else 0
    bx = (x + off) % 16
    if y % 8 == 0 or bx == 0:
        return 1
    if y % 8 == 1 or bx == 1:
        return 2
    if y % 8 == 7 or bx == 15:
        return 3
    return 3 if (x * 7 + y * 13) % 23 == 0 else 0


def door(x, y):
    """32x32. 0 panel, 1 seam, 2 highlight, 3 handle."""
    if x in (0, 15, 16, 31) or y in (0, 31):
        return 1
    if x in (1, 17) or y == 1:
        return 2
    if 13 <= x <= 14 and 14 <= y <= 18:
        return 3
    return 0


# --------------------------------------------------------------- sprites
def drone_pixel(u, v):
    r2 = u * u + v * v
    if r2 < 0.10 ** 2: return 1
    if r2 < 0.30 ** 2: return 0
    if r2 < 0.62 ** 2: return 1
    if abs(v) < 0.16 and 0.55 < abs(u) < 0.98: return 1
    if abs(u) < 0.10 and -1.0 < v < -0.55: return 1
    return 0


FRAMES = [4, 6, 8, 10, 12, 14, 16, 18, 21]


def draw_drone(img, px, py, ang, ox, oy, wall_d):
    dx, dy = math.cos(ang), math.sin(ang)
    plx, ply = -dy * 0.66, dx * 0.66
    inv = 1 / (plx * dy - dx * ply)
    rx, ry = ox - px, oy - py
    tx, ty = inv * (dy * rx - dx * ry), inv * (-ply * rx + plx * ry)
    if ty <= 0.05:
        return
    sx = int(160 * (1 + tx / ty))
    col = min(39, max(0, sx // 8))
    if ty >= wall_d[col]:
        return                                      # behind the wall
    h = 0.8 * halfh(ty)
    if h < 3.5:
        return
    if h <= 21.5:
        fh, m = min(FRAMES, key=lambda f: abs(f - h)), 1
    else:
        fh, m = min(FRAMES[3:], key=lambda f: abs(f - min(21, h / 2))), 2
    fw = min(24, round(fh * 24 / 21))
    x0, y0 = sx - fw * m // 2, 100 - fh * m // 2
    for y in range(fh):
        for x in range(fw):
            if drone_pixel((x + .5) / fw * 2 - 1, (y + .5) / fh * 2 - 1):
                for a in range(m):
                    for b in range(m):
                        X, Y = x0 + x * m + a, y0 + y * m + b
                        if 0 <= X < 320 and 0 <= Y < 200:
                            img[Y][X] = LRED


# ---------------------------------------------------------------- renderers
def render(mode, px, py, ang, drone):
    img = [[0] * 320 for _ in range(200)]
    rays = cast(px, py, ang, 80 if mode == "bitmap" else 40)
    wall_d = [r[0] for r in cast(px, py, ang, 40)]
    width = 320 // len(rays)
    for c, (d, side, t, u) in enumerate(rays):
        hh = halfh(d)
        top, bot = 100 - hh, 100 + hh
        wallbg = DARK if side else LIT
        for y in range(200):
            row = y // 8
            fg = CEIL if row <= 12 else FLOOR        # colour RAM, set once
            for x in range(c * width, (c + 1) * width):
                if y < top:
                    col = CEIL
                elif y >= bot:
                    col = FLOOR
                elif mode == "flat":
                    solid = 8 * row >= top and 8 * row + 8 <= bot
                    seam = t == "D" and solid and x % 8 in (0, 7)
                    col = fg if seam else wallbg
                elif mode == "pattern":
                    solid = 8 * row >= top and 8 * row + 8 <= bot
                    if not solid:
                        col = wallbg                 # edge cells: plain, as now
                    else:
                        v = (8 * row + 4 - top) / (bot - top)
                        piece_x, piece_y = int(u * 4) % 4, min(3, int(v * 4))
                        tex = door if t == "D" else stone
                        texel = tex(piece_x * 8 + x % 8, piece_y * 8 + y % 8)
                        col = fg if texel in (1, 3) else wallbg
                else:                                # bitmap
                    v = (y + 0.5 - top) / (bot - top)
                    tx, tyy = min(31, int(u * 32)), min(31, int(v * 32))
                    if t == "D":
                        texel = door(tx, tyy)
                        col = [GREY, DGREY, LGREY, YELLOW][texel]
                        if side:
                            col = {GREY: DGREY, LGREY: GREY, DGREY: BLACK}.get(col, col)
                    else:
                        texel = stone(tx, tyy)
                        col = ([LBLUE, DGREY, CYAN, BLUE] if not side
                               else [BLUE, BLACK, LBLUE, DGREY])[texel]
                img[y][x] = col
    if mode == "bitmap":
        limit_cells(img)
    draw_drone(img, px, py, ang, drone[0], drone[1], wall_d)
    return img


def limit_cells(img, bg=BLACK):
    """Multicolour bitmap: per 4x8 cell (8 screen pixels wide), the shared
    background plus at most 3 other colours. Extra colours take the nearest
    allowed one."""
    for cy in range(25):
        for cx in range(40):
            cells = [(y, x) for y in range(cy * 8, cy * 8 + 8) for x in range(cx * 8, cx * 8 + 8)]
            count = {}
            for y, x in cells:
                count[img[y][x]] = count.get(img[y][x], 0) + 1
            others = sorted((c for c in count if c != bg), key=lambda c: -count[c])[:3]
            allowed = [bg] + others
            for y, x in cells:
                c = img[y][x]
                if c not in allowed:
                    img[y][x] = min(allowed, key=lambda a: sum((p - q) ** 2 for p, q in zip(PAL[a], PAL[c])))


# ----------------------------------------------------------------- compose
def to_image(img, scale=2, border=24):
    w, h = 320 * scale + 2 * border, 200 * scale + 2 * border
    out = Image.new("RGB", (w, h), PAL[BLACK])
    px = out.load()
    for y in range(200):
        for x in range(320):
            for a in range(scale):
                for b in range(scale):
                    px[border + x * scale + a, border + y * scale + b] = PAL[img[y][x]]
    return out


def main():
    views = [((2.3, 1.55, math.radians(14)), (6.2, 2.6)),      # down the corridor
             ((6.6, 1.5, math.radians(-25)), (12.5, 2.5))]     # close to a wall
    panels = [
        ("flat", "Now: plain walls", "40 columns, about 50 fps (measured)"),
        ("pattern", "1. Pattern textures (characters)", "40 columns, about 50 fps (estimate)"),
        ("bitmap", "2. Bitmap textures (multicolour)", "80 rays, about 10-17 fps (estimate)"),
    ]
    font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 22)
    small = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 18)
    rows = [[to_image(render(m, *view, drone)) for m, _, _ in panels] for view, drone in views]
    w, h = rows[0][0].size
    sheet = Image.new("RGB", (3 * w + 40, len(rows) * (h + 20) + 70), "white")
    d = ImageDraw.Draw(sheet)
    for r, imgs in enumerate(rows):
        for i, im in enumerate(imgs):
            sheet.paste(im, (i * (w + 20), r * (h + 20)))
    y = len(rows) * (h + 20)
    for i, (_, title, sub) in enumerate(panels):
        d.text((i * (w + 20) + 4, y), title, fill="black", font=font)
        d.text((i * (w + 20) + 4, y + 32), sub, fill=(80, 80, 80), font=small)
    sheet.save(sys.argv[2])


main()
