#!/usr/bin/env python3
"""Cartridge schematic and wiring list, from one netlist.

    tools/gen_schematic.py docs/hardware

writes schematic.svg and netlist.md there. The netlist below is the only
source: every pin of every part names its net, the drawing joins pins by
net label, and the check at the end fails if a net reaches only one pin.
"""
import sys
from collections import defaultdict
from html import escape
from pathlib import Path

NC = None   # pin not connected

# ---------------------------------------------------------------- parts
# A box part: (ref, value, x, y, width, left pins, right pins, note).
# Each pin is (number, name, net). Pins are drawn top to bottom.

def lvc245(ref, x, y, dir_net, oe_net, b_nets, a_nets, note):
    left = [(1, "DIR", dir_net)]
    left += [(18 - i, f"B{i + 1}", b_nets[i]) for i in range(8)]
    left += [(10, "GND", "GND")]
    right = [(20, "VCC", "+3V3")]
    right += [(2 + i, f"A{i + 1}", a_nets[i]) for i in range(8)]
    right += [(19, "/OE", oe_net)]
    return (ref, "74LVC245A", x, y, 120, left, right, note)


C64_A = [f"C64_A{i}" for i in range(8)]
A = [f"A{i}" for i in range(8)]
C64_D = [f"C64_D{i}" for i in range(8)]
BD = [f"BD{i}" for i in range(8)]
D = [f"D{i}" for i in range(8)]

# Expansion port, seen from the front of the C64: top row 1-22, bottom A-Z.
J1_TOP = [
    (1, "GND", "GND"), (2, "+5V", "+5V"), (3, "+5V", "+5V"),
    (4, "/IRQ", "C64_/IRQ"), (5, "R/W", "C64_R/W"), (6, "DOT CLK", NC),
    (7, "/I/O1", "C64_/IO1"), (8, "/GAME", NC), (9, "/EXROM", NC),
    (10, "/I/O2", "C64_/IO2"), (11, "/ROML", NC), (12, "BA", NC),
    (13, "/DMA", NC),
] + [(14 + i, f"D{7 - i}", C64_D[7 - i]) for i in range(8)] + [
    (22, "GND", "GND"),
]
J1_BOTTOM = [
    ("A", "GND", "GND"), ("B", "/ROMH", NC), ("C", "/RESET", "C64_/RESET"),
    ("D", "/NMI", NC), ("E", "PHI2", "C64_PHI2"),
    ("F", "A15", NC), ("H", "A14", NC), ("J", "A13", NC), ("K", "A12", NC),
    ("L", "A11", NC), ("M", "A10", NC), ("N", "A9", NC), ("P", "A8", NC),
] + [(l, f"A{7 - i}", C64_A[7 - i]) for i, l in enumerate("RSTUVWXY")] + [
    ("Z", "GND", "GND"),
]

# Pico 2: physical pins 1-20 down the left, 40-21 down the right (USB at top).
PICO_LEFT = [
    (1, "GP0", "D0"), (2, "GP1", "D1"), (3, "GND", "GND"),
    (4, "GP2", "D2"), (5, "GP3", "D3"), (6, "GP4", "D4"), (7, "GP5", "D5"),
    (8, "GND", "GND"), (9, "GP6", "D6"), (10, "GP7", "D7"),
    (11, "GP8", "A0"), (12, "GP9", "A1"), (13, "GND", "GND"),
    (14, "GP10", "A2"), (15, "GP11", "A3"), (16, "GP12", "A4"),
    (17, "GP13", "A5"), (18, "GND", "GND"), (19, "GP14", "A6"),
    (20, "GP15", "A7"),
]
PICO_RIGHT = [
    (40, "VBUS", NC), (39, "VSYS", "VSYS"), (38, "GND", "GND"),
    (37, "3V3_EN", NC), (36, "3V3(OUT)", "+3V3"), (35, "ADC_VREF", NC),
    (34, "GP28", NC), (33, "GND", "GND"), (32, "GP27", NC),
    (31, "GP26", NC), (30, "RUN", NC), (29, "GP22", "RST_OUT"), (28, "GND", "GND"),
    (27, "GP21", "IRQ_OUT"), (26, "GP20", "/RESET"), (25, "GP19", "/IO2"),
    (24, "GP18", "/IO1"), (23, "GND", "GND"), (22, "GP17", "R/W"),
    (21, "GP16", "PHI2"),
]

BOXES = [
    ("J1", "C64 expansion port (cartridge edge)", 170, 150, 110,
     J1_TOP, J1_BOTTOM,
     "Top row 1-22 on the left, bottom row A-Z on the right. "
     "/GAME and /EXROM stay open: no ROM is mapped, only I/O1 and I/O2."),
    lvc245("U1", 600, 110, "GND", "GND", C64_A, A,
           "Address in. DIR low: B to A."),
    lvc245("U2", 600, 430, "GND", "GND",
           ["C64_PHI2", "C64_R/W", "C64_/IO1", "C64_/IO2", "C64_/RESET",
            "GND", "GND", "GND"],
           ["PHI2", "R/W", "/IO1", "/IO2", "/RESET", NC, NC, NC],
           "Control in. DIR low: B to A. Unused inputs grounded."),
    lvc245("U3", 600, 750, "R/W", "/DOE", C64_D, BD,
           "Data. DIR = R/W: the C64 reading drives A to B. "
           "Enabled only while PHI2 is high and /IO1 or /IO2 is low."),
    ("U4", "74AHC00", 1010, 800, 110,
     [(1, "1A", "/IO1"), (2, "1B", "/IO2"), (3, "1Y", "IOSEL"),
      (4, "2A", "IOSEL"), (5, "2B", "PHI2"), (6, "2Y", "/DOE"),
      (7, "GND", "GND")],
     [(14, "VCC", "+3V3"), (13, "4B", "GND"), (12, "4A", "GND"),
      (11, "4Y", NC), (10, "3B", "GND"), (9, "3A", "GND"), (8, "3Y", NC)],
     "IOSEL = /IO1 NAND /IO2. /DOE = IOSEL NAND PHI2."),
    ("Q1", "2N3904", 330, 790, 70,
     [(2, "B", "Q1_B"), (1, "E", "GND")], [(3, "C", "C64_/IRQ")],
     "/IRQ out: GP21 high pulls the C64's /IRQ low. Open collector, "
     "so it only ever pulls down."),
    ("Q2", "2N3904", 330, 955, 70,
     [(2, "B", "Q2_B"), (1, "E", "GND")], [(3, "C", "C64_/RESET")],
     "/RESET out: GP22 high resets the C64. GP20 sees it too."),
    ("A1", "Raspberry Pi Pico 2", 1310, 110, 120, PICO_LEFT, PICO_RIGHT,
     "Pins as on the board, USB at the top. Powered from the C64 "
     "through D1; USB can stay plugged in."),
]

# Two-terminal parts: (ref, kind, value, x, y, net 1, net 2).
# A diode's net 1 is its anode; a polarised capacitor's (CP) is its + lead.
TWO = (
    [(f"R{i + 1}", "R", "33R", 1010, 130 + 36 * i, D[i], BD[i])
     for i in range(8)]
    + [("R9", "R", "10k", 1010, 490, "C64_PHI2", "GND"),
       ("D1", "D", "1N5817", 1010, 580, "+5V", "VSYS"),
       ("C5", "CP", "10u", 1010, 640, "+5V", "GND"),
       ("C6", "CP", "10u", 1010, 700, "+3V3", "GND"),
       ("R10", "R", "4k7", 110, 800, "IRQ_OUT", "Q1_B"),
       ("R11", "R", "10k", 110, 836, "Q1_B", "GND"),
       ("R12", "R", "4k7", 110, 965, "RST_OUT", "Q2_B"),
       ("R13", "R", "10k", 110, 1001, "Q2_B", "GND")]
    + [(f"C{i + 1}", "C", "100n", 1310, 720 + 40 * i, "+3V3", "GND")
       for i in range(4)]
)
TWO_NOTES = {
    "R1": "R1-R8: series resistors between the Pico and U3, "
          "so a brief bus fight can't hurt either side.",
    "R9": "Holds PHI2 low when the C64 is off and the Pico runs from USB.",
    "C1": "C1-C4: one beside each of U1-U4.",
    "R11": "R11, R13 keep Q1 and Q2 off while the Pico boots or is flashed.",
}

# ---------------------------------------------------------------- checks

def all_pins():
    for ref, value, *_rest in BOXES:
        left, right = _rest[3], _rest[4]
        for num, name, net in left + right:
            yield ref, num, name, net
    for ref, kind, value, x, y, n1, n2 in TWO:
        a, b = ("A", "K") if kind == "D" else (1, 2)
        yield ref, a, "", n1
        yield ref, b, "", n2


def nets():
    out = defaultdict(list)
    for ref, num, name, net in all_pins():
        if net is not None:
            out[net].append((ref, num, name))
    return out


def check():
    bad = [n for n, p in nets().items() if len(p) < 2]
    if bad:
        sys.exit("nets with only one pin: " + ", ".join(sorted(bad)))

# ---------------------------------------------------------------- drawing

PITCH = 22
STUB = 30
POWER = {"GND", "+5V", "+3V3", "VSYS"}


def net_class(net):
    if net in POWER:
        return "pwr"
    return "c64" if net.startswith("C64_") else "low"


class Svg:
    def __init__(self):
        self.out = []

    def add(self, s):
        self.out.append(s)

    def text(self, x, y, s, cls="", anchor="start"):
        self.add(f'<text x="{x}" y="{y}" class="{cls}" '
                 f'text-anchor="{anchor}">{escape(str(s))}</text>')

    def line(self, x1, y1, x2, y2, cls="w"):
        self.add(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" '
                 f'class="{cls}"/>')

    def wrap(self, x, y, s, width, cls="note"):
        words, line, lines = s.split(), "", []
        for w in words:
            if len(line) + len(w) + 1 > width:
                lines.append(line)
                line = w
            else:
                line = (line + " " + w).strip()
        lines.append(line)
        for i, l in enumerate(lines):
            self.text(x, y + 14 * i, l, cls)


def net_label(svg, x, y, net, side):
    if net is None:
        svg.add(f'<path d="M{x - 4},{y - 4} l8,8 m0,-8 l-8,8" class="nc"/>')
        return
    anchor = "end" if side == "left" else "start"
    dx = -4 if side == "left" else 4
    svg.text(x + dx, y + 4, net, "net " + net_class(net), anchor)


def draw_box(svg, ref, value, x, y, w, left, right, note):
    rows = max(len(left), len(right))
    h = rows * PITCH + 10
    svg.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" class="box"/>')
    svg.text(x + w / 2, y - 22, ref, "ref", "middle")
    svg.text(x + w / 2, y - 8, value, "val", "middle")
    for side, pins in (("left", left), ("right", right)):
        for i, (num, name, net) in enumerate(pins):
            py = y + 16 + i * PITCH
            if side == "left":
                x0, x1 = x - STUB, x
                svg.text(x + 5, py + 4, name, "pin")
            else:
                x0, x1 = x + w, x + w + STUB
                svg.text(x + w - 5, py + 4, name, "pin", "end")
            svg.line(x0, py, x1, py)
            svg.text((x0 + x1) / 2, py - 3, num, "num", "middle")
            net_label(svg, x0 if side == "left" else x1, py, net, side)
    if note:
        svg.wrap(x - STUB, y + h + 20, note, 44)


def draw_two(svg, ref, kind, value, x, y, n1, n2):
    # x is the symbol's left end; leads 24 px each side of a 36 px body.
    a, b = x, x + 84
    svg.line(a, y, a + 24, y)
    svg.line(a + 60, y, b, y)
    if kind == "R":
        svg.add(f'<rect x="{a + 24}" y="{y - 6}" width="36" height="12" '
                f'class="box"/>')
    elif kind in ("C", "CP"):
        if kind == "CP":
            svg.text(a + 31, y - 4, "+", "val", "middle")
        svg.line(a + 24, y, a + 38, y)
        svg.line(a + 46, y, a + 60, y)
        svg.line(a + 38, y - 9, a + 38, y + 9, "plate")
        svg.line(a + 46, y - 9, a + 46, y + 9, "plate")
    elif kind == "D":
        svg.line(a + 24, y, a + 32, y)
        svg.line(a + 52, y, a + 60, y)
        svg.add(f'<path d="M{a + 32},{y - 8} L{a + 52},{y} L{a + 32},{y + 8} Z" '
                f'class="box"/>')
        svg.line(a + 52, y - 8, a + 52, y + 8, "plate")
    svg.text(a + 42, y - 12, f"{ref}  {value}", "val", "middle")
    net_label(svg, a, y, n1, "left")
    net_label(svg, b, y, n2, "right")


STYLE = """
text { font-family: Helvetica, Arial, sans-serif; font-size: 11px; fill: #222; }
.ref { font-weight: bold; font-size: 13px; }
.val { font-size: 11px; fill: #444; }
.pin { font-size: 10px; }
.num { font-size: 8px; fill: #777; }
.net { font-size: 10px; font-weight: bold; }
.net.c64 { fill: #b35900; }
.net.low { fill: #1f5fa8; }
.net.pwr { fill: #b01c1c; }
.note { font-size: 10px; fill: #555; font-style: italic; }
.title { font-size: 20px; font-weight: bold; }
.sub { font-size: 12px; fill: #555; }
.box { fill: #fffbea; stroke: #333; stroke-width: 1.2; }
.w { stroke: #333; stroke-width: 1.2; }
.plate { stroke: #333; stroke-width: 2.2; }
.nc { stroke: #999; stroke-width: 1.2; fill: none; }
"""


def render():
    svg = Svg()
    W, H = 1660, 1080
    svg.add(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" '
            f'height="{H}" viewBox="0 0 {W} {H}">')
    svg.add(f"<style>{STYLE}</style>")
    svg.add(f'<rect width="{W}" height="{H}" fill="white"/>')
    svg.text(40, 40, "c64-copro cartridge: Pico 2 prototype", "title")
    svg.text(40, 60, "Pins with the same net label are joined. "
             "Orange: C64 side, 5 V. Blue: Pico side, 3.3 V. Red: power. "
             "X: not connected. Generated by tools/gen_schematic.py.", "sub")
    for b in BOXES:
        draw_box(svg, *b)
    for t in TWO:
        draw_two(svg, *t)
    for ref, note in TWO_NOTES.items():
        x, y = next((t[3], t[4]) for t in TWO if t[0] == ref)
        if ref == "C1":
            svg.wrap(x - 20, y + 4 * 40 - 6, note, 40)
        elif ref == "R1":
            svg.wrap(x - 20, y + 8 * 36 - 10, note, 40)
        elif ref == "R11":
            svg.wrap(x - 20, y + 4 * 40 + 46, note, 40)
        else:
            svg.wrap(x - 20, y + 22, note, 40)
    svg.add("</svg>")
    return "\n".join(svg.out) + "\n"


def netlist_md():
    order = lambda n: (net_class(n) != "pwr", net_class(n), n)
    out = ["# Wiring list", "",
           "Generated by `tools/gen_schematic.py` from the same netlist as "
           "[schematic.svg](schematic.svg). Each row is one net: join every "
           "pin in it. Tick them off as you wire.", "",
           "| Net | Pins |", "|---|---|"]
    for net, pins in sorted(nets().items(), key=lambda kv: order(kv[0])):
        cells = ", ".join(f"{r}.{n}" + (f" ({nm})" if nm else "")
                          for r, n, nm in pins)
        out.append(f"| `{net}` | {cells} |")
    return "\n".join(out) + "\n"


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    check()
    dest = Path(sys.argv[1])
    dest.mkdir(parents=True, exist_ok=True)
    (dest / "schematic.svg").write_text(render())
    (dest / "netlist.md").write_text(netlist_md())


if __name__ == "__main__":
    main()
