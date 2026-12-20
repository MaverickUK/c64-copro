#!/usr/bin/env python3
"""KiCad schematic and project for the cartridge, from the netlist in
tools/gen_schematic.py.

    tools/gen_kicad.py docs/hardware/kicad

writes c64-copro.kicad_sch, the project symbol library and the library
tables. Then, with kicad-cli, it exports KiCad's own netlist of the
schematic and checks that every net matches gen_schematic.py pin for pin.
tools/kicad_board.py builds the board from that exported netlist.
"""
import re
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_schematic as net  # noqa: E402

PROJECT = "c64-copro"
LIB = PROJECT
STOCK_SYMBOLS = Path("/Applications/KiCad/KiCad.app/Contents/SharedSupport/symbols")
G = 2.54
POWER_NETS = {"GND", "+5V", "+3V3", "VSYS"}
FLAGGED = ["GND", "+5V", "VSYS"]       # nets no power-output pin drives

FOOTPRINTS = {
    "J1": f"{LIB}:C64_Cartridge_Edge",
    "U1": "Package_DIP:DIP-20_W7.62mm_Socket_LongPads",
    "U2": "Package_DIP:DIP-20_W7.62mm_Socket_LongPads",
    "U3": "Package_DIP:DIP-20_W7.62mm_Socket_LongPads",
    "U4": "Package_DIP:DIP-14_W7.62mm_Socket_LongPads",
    "A1": "Module:RaspberryPi_Pico_Common_THT",
    "Q": "Package_TO_SOT_THT:TO-92_Inline_Wide",
    "R": "Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P7.62mm_Horizontal",
    "C": "Capacitor_THT:C_Disc_D5.0mm_W2.5mm_P2.50mm",
    "CP": "Capacitor_THT:CP_Radial_D5.0mm_P2.00mm",
    "D": "Diode_THT:D_DO-41_SOD81_P10.16mm_Horizontal",
}


def u(*parts):
    """A UUID that stays the same from run to run."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "c64-copro/" + "/".join(map(str, parts))))


def q(s):
    s = str(s).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return '"' + s + '"'


def f(v):
    return f"{v:.4f}".rstrip("0").rstrip(".")


def overbar(name):
    """'/OE' -> '~{OE}', 'C64_/IO1' -> 'C64_~{IO1}', 'R/W' -> 'R/~{W}'."""
    if name is None:
        return None
    if name.endswith("R/W"):
        return name[:-3] + "R/~{W}"
    if name.startswith("/"):
        return "~{" + name[1:] + "}"
    return re.sub(r"_/(.+)$", r"_~{\1}", name)


def kicad_net(n):
    """The name KiCad gives the net: power nets as they are, labels under the root sheet."""
    return n if n in POWER_NETS else "/" + overbar(n)


# ------------------------------------------------------------ symbols

FONT = "(effects (font (size 1.27 1.27)))"
HIDE = "(effects (font (size 1.27 1.27)) (hide yes))"


def pin_type(ref, name):
    if ref.startswith(("J", "R", "C", "D", "Q")):
        return "passive"
    if name in ("VCC",):
        return "power_in"
    if name == "GND":
        return "power_in"
    if ref.startswith("A"):
        return {"3V3(OUT)": "power_out", "VSYS": "power_in"}.get(
            name, "bidirectional" if name.startswith("GP") else "passive")
    if ref == "U4":
        return "output" if name.endswith("Y") else "input"
    return "input" if name in ("DIR", "/OE") else "bidirectional"


class Symbol:
    """A symbol: its library text and where its pins are (symbol units, y up)."""

    def __init__(self, name, body, pins, props, descr=""):
        self.name, self.body, self.pins, self.props, self.descr = name, body, pins, props, descr

    def lib(self, prefix):
        full = f"{prefix}{self.name}"
        pins = []
        for p in self.pins:
            pins.append(
                f'(pin {p["type"]} line (at {f(p["x"])} {f(p["y"])} {p["angle"]}) '
                f'(length {f(p["len"])}) (name {q(overbar(p["name"]) or "")} {FONT}) '
                f'(number {q(p["num"])} {FONT}))')
        ref_y, val_y = self.props
        return (
            f'(symbol {q(full)} (pin_names (offset 0.762){" (hide yes)" if getattr(self, "hide_pin_names", False) else ""}) (exclude_from_sim no) '
            f'(in_bom yes) (on_board yes)\n'
            f'  (property "Reference" {q(self.ref_prefix)} (at 0 {f(ref_y)} 0) {FONT})\n'
            f'  (property "Value" {q(self.name)} (at 0 {f(val_y)} 0) {FONT})\n'
            f'  (property "Footprint" "" (at 0 0 0) {HIDE})\n'
            f'  (property "Datasheet" "" (at 0 0 0) {HIDE})\n'
            f'  (property "Description" {q(self.descr)} (at 0 0 0) {HIDE})\n'
            f'  (symbol {q(self.name + "_0_1")} {self.body})\n'
            f'  (symbol {q(self.name + "_1_1")}\n    ' + "\n    ".join(pins) + "))")


def box_symbol(name, ref, left, right, hw, descr):
    rows = max(len(left), len(right))
    top = ((rows - 1) // 2) * G
    pins = []
    for side, plist in (("L", left), ("R", right)):
        for i, (num, pname, _net) in enumerate(plist):
            pins.append({
                "num": str(num), "name": pname, "type": pin_type(ref, pname),
                "x": -(hw + G) if side == "L" else hw + G, "y": top - i * G,
                "angle": 0 if side == "L" else 180, "len": G})
    y1, y2 = top + G, top - rows * G
    body = (f"(rectangle (start {f(-hw)} {f(y1)}) (end {f(hw)} {f(y2)}) "
            f"(stroke (width 0.254) (type default)) (fill (type background)))")
    s = Symbol(name, body, pins, (y1 + 1.27, y2 - 1.27), descr)
    s.ref_prefix = re.sub(r"\d+$", "", ref)
    return s


def two_symbol(kind):
    stroke = "(stroke (width 0.254) (type default))"
    if kind == "R":
        body = f"(rectangle (start -2.54 1.016) (end 2.54 -1.016) {stroke} (fill (type none)))"
        nums, name, descr = ("1", "2"), "R", "Resistor"
    elif kind in ("C", "CP"):
        body = (f"(polyline (pts (xy -0.635 -1.778) (xy -0.635 1.778)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy 0.635 -1.778) (xy 0.635 1.778)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy -2.54 0) (xy -0.635 0)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy 0.635 0) (xy 2.54 0)) {stroke} (fill (type none)))")
        if kind == "CP":
            body += (f" (polyline (pts (xy -2.032 1.524) (xy -2.032 0.508)) {stroke} (fill (type none)))"
                     f" (polyline (pts (xy -2.54 1.016) (xy -1.524 1.016)) {stroke} (fill (type none)))")
        nums, name = ("1", "2"), kind
        descr = "Polarised capacitor, pin 1 +" if kind == "CP" else "Capacitor"
    else:   # Schottky diode, anode on the left. Footprint pads: 1 cathode, 2 anode.
        body = (f"(polyline (pts (xy -1.27 1.27) (xy 1.27 0) (xy -1.27 -1.27) (xy -1.27 1.27)) "
                f"{stroke} (fill (type none))) "
                f"(polyline (pts (xy 1.778 1.27) (xy 1.778 1.778) (xy 1.27 1.778)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy 1.27 -1.778) (xy 0.762 -1.778) (xy 0.762 -1.27)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy 1.27 1.27) (xy 1.27 -1.27)) {stroke} (fill (type none))) "
                f"(polyline (pts (xy -2.54 0) (xy 2.54 0)) {stroke} (fill (type none)))")
        nums, name, descr = ("2", "1"), "D_Schottky", "Schottky diode"
    pins = [{"num": nums[0], "name": "", "type": "passive", "x": -5.08, "y": 0, "angle": 0, "len": G},
            {"num": nums[1], "name": "", "type": "passive", "x": 5.08, "y": 0, "angle": 180, "len": G}]
    s = Symbol(name, body, pins, (2.54, -2.54), descr)
    s.ref_prefix = {"R": "R", "C": "C", "CP": "C", "D": "D"}[kind]
    return s


def npn_symbol():
    st = "(stroke (width 0.254) (type default)) (fill (type none))"
    body = (f"(circle (center 0.762 0) (radius 3.302) {st}) "
            f"(polyline (pts (xy -2.54 0) (xy -0.762 0)) {st}) "
            f"(polyline (pts (xy -0.762 1.905) (xy -0.762 -1.905)) {st}) "
            f"(polyline (pts (xy -0.762 0.635) (xy 2.54 2.54)) {st}) "
            f"(polyline (pts (xy -0.762 -0.635) (xy 2.54 -2.54)) {st}) "
            f"(polyline (pts (xy 1.27 -2.286) (xy 1.778 -1.778) (xy 2.286 -2.794) (xy 1.27 -2.286)) "
            f"(stroke (width 0.254) (type default)) (fill (type outline)))")
    pins = [
        {"num": "2", "name": "B", "type": "passive", "x": -5.08, "y": 0, "angle": 0, "len": 2.54},
        {"num": "3", "name": "C", "type": "passive", "x": 2.54, "y": 5.08, "angle": 270, "len": 2.54},
        {"num": "1", "name": "E", "type": "passive", "x": 2.54, "y": -5.08, "angle": 90, "len": 2.54},
    ]
    s = Symbol("2N3904", body, pins, (4.445, -4.445), "NPN transistor, TO-92 E-B-C")
    s.ref_prefix = "Q"
    s.hide_pin_names = True
    return s


# ------------------------------------------------------------ stock power symbols

def stock_block(lib_text, name):
    start = lib_text.index(f'(symbol "{name}"')
    depth = 0
    for i in range(start, len(lib_text)):
        c = lib_text[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return lib_text[start:i + 1]
    raise ValueError(name)


def power_symbols():
    text = (STOCK_SYMBOLS / "power.kicad_sym").read_text()
    out = {}
    for name in ("GND", "+5V", "+3V3", "PWR_FLAG"):
        out[name] = stock_block(text, name).replace(f'(symbol "{name}"', f'(symbol "power:{name}"', 1)
    # VSYS: the stock +5V symbol renamed.
    v = stock_block(text, "+5V")
    v = v.replace('(symbol "+5V"', '(symbol "VSYS"', 1)
    v = v.replace('(property "Value" "+5V"', '(property "Value" "VSYS"')
    v = v.replace('"+5V_0_1"', '"VSYS_0_1"').replace('"+5V_1_1"', '"VSYS_1_1"')
    v = v.replace('name \\"+5V\\"', 'name \\"VSYS\\"')
    out["VSYS"] = v
    return out


# ------------------------------------------------------------ placement (sheet mm, y down)

B = {b[0]: b for b in net.BOXES}
T = {t[0]: t for t in net.TWO}

BOX_PLACE = {        # ref: (x, y, half width)
    "J1": (63.5, 101.6, 10.16),
    "U1": (139.7, 63.5, 7.62),
    "U2": (139.7, 109.22, 7.62),
    "U3": (139.7, 154.94, 7.62),
    "U4": (205.74, 182.88, 7.62),
    "A1": (292.1, 101.6, 10.16),
}
TWO_PLACE = {f"R{i + 1}": (205.74, 55.88 + 7.62 * i) for i in range(8)}
TWO_PLACE.update({
    "R9": (205.74, 116.84), "D1": (205.74, 127.0), "C5": (205.74, 137.16), "C6": (205.74, 147.32),
    "R10": (45.72, 162.56), "R11": (45.72, 172.72), "R12": (45.72, 195.58), "R13": (45.72, 205.74),
})
TWO_PLACE.update({f"C{i + 1}": (292.1, 147.32 + 7.62 * i) for i in range(4)})
Q_PLACE = {"Q1": (76.2, 162.56), "Q2": (76.2, 195.58)}
POWER_PLACE = (355.6, 66.04)

NOTES = [
    (40.64, 140.97, "J1: C64 expansion port, the cartridge's edge fingers.\n"
                    "Top row 1-22 on the component side, A-Z underneath.\n"
                    "/GAME and /EXROM stay open: only I/O1 and I/O2 are used."),
    (124.46, 83.82, "U1 address and U2 control: fixed direction (B to A), always on."),
    (124.46, 175.26, "U3 data: DIR = R/~{W}. Enabled only while PHI2 is high\n"
                     "and ~{IO1} or ~{IO2} is low (U4)."),
    (190.5, 200.66, "U4: IOSEL = ~{IO1} NAND ~{IO2}; ~{DOE} = IOSEL NAND PHI2."),
    (190.5, 50.8, "R1-R8: series resistors between the Pico and U3."),
    (190.5, 154.94, "R9 holds PHI2 low when the C64 is off and the Pico runs\n"
                    "from USB. D1 lets USB and the C64 both power the Pico."),
    (35.56, 215.9, "Q1 pulls the C64's ~{IRQ} low and Q2 its ~{RESET}, open collector.\n"
                   "R11 and R13 keep them off while the Pico boots or is flashed."),
    (276.86, 177.8, "C1-C4: 100 nF, one beside each of U1-U4."),
]


class Sheet:
    def __init__(self):
        self.items = []
        self.root = u("root")
        self.n = 0

    def uid(self):
        self.n += 1
        return u("item", self.n)

    def wire(self, x1, y1, x2, y2):
        self.items.append(f"(wire (pts (xy {f(x1)} {f(y1)}) (xy {f(x2)} {f(y2)})) "
                          f"(stroke (width 0) (type default)) (uuid {q(self.uid())}))")

    def label(self, x, y, text, outward):
        angle, just = {"L": (180, "right"), "R": (0, "left"),
                       "U": (90, "left"), "D": (270, "right")}[outward]
        self.items.append(f"(label {q(text)} (at {f(x)} {f(y)} {angle}) "
                          f"(effects (font (size 1.27 1.27)) (justify {just} bottom)) "
                          f"(uuid {q(self.uid())}))")

    def no_connect(self, x, y):
        self.items.append(f"(no_connect (at {f(x)} {f(y)}) (uuid {q(self.uid())}))")

    def text(self, x, y, s):
        self.items.append(f"(text {q(s)} (exclude_from_sim no) (at {f(x)} {f(y)} 0) "
                          f"(effects (font (size 1.27 1.27)) (justify left)) (uuid {q(self.uid())}))")

    def symbol(self, lib_id, ref, value, x, y, footprint, pins, ref_at, val_at,
               in_bom=True, hide_ref=False):
        pin_s = " ".join(f"(pin {q(p)} (uuid {q(u(ref, 'pin', p))}))" for p in pins)
        yn = "yes" if in_bom else "no"
        self.items.append(
            f"(symbol (lib_id {q(lib_id)}) (at {f(x)} {f(y)} 0) (unit 1) "
            f"(exclude_from_sim no) (in_bom {yn}) (on_board {yn}) (dnp no) (uuid {q(u(ref))})\n"
            f"  (property \"Reference\" {q(ref)} (at {f(ref_at[0])} {f(ref_at[1])} 0) "
            f"{HIDE if hide_ref else FONT})\n"
            f"  (property \"Value\" {q(value)} (at {f(val_at[0])} {f(val_at[1])} 0) {FONT})\n"
            f"  (property \"Footprint\" {q(footprint)} (at {f(x)} {f(y)} 0) {HIDE})\n"
            f"  (property \"Datasheet\" \"\" (at {f(x)} {f(y)} 0) {HIDE})\n"
            f"  {pin_s}\n"
            f"  (instances (project {q(PROJECT)} (path {q('/' + self.root)} "
            f"(reference {q(ref)}) (unit 1)))))")

    def pin_net(self, px, py, outward, netname):
        """Wire stub out of a pin, ending in a net label or a no-connect flag."""
        if netname is None:
            self.no_connect(px, py)
            return
        dx, dy = {"L": (-G, 0), "R": (G, 0), "U": (0, -G), "D": (0, G)}[outward]
        self.wire(px, py, px + dx, py + dy)
        self.label(px + dx, py + dy, overbar(netname), outward)


def build_sheet():
    sheet = Sheet()
    libs = {}

    for ref, (x, y, hw) in BOX_PLACE.items():
        _r, value, _bx, _by, _w, left, right, _note = B[ref]
        lib_name = {"J1": "C64_Expansion_Port", "A1": "RaspberryPi_Pico_2"}.get(ref, value)
        if lib_name not in libs:
            descr = {"C64_Expansion_Port": "C64 expansion port, cartridge edge, 2x22",
                     "RaspberryPi_Pico_2": "Raspberry Pi Pico 2 (RP2350), board pin numbers",
                     "74LVC245A": "Octal bus transceiver, 3-state, 5 V tolerant",
                     "74AHC00": "Quad 2-input NAND, one box for all four gates"}[lib_name]
            libs[lib_name] = box_symbol(lib_name, ref, left, right, hw, descr)
        sym = libs[lib_name]
        rows = max(len(left), len(right))
        top = ((rows - 1) // 2) * G
        sheet.symbol(f"{LIB}:{lib_name}", ref, value if ref != "J1" else "C64 expansion port",
                     x, y, FOOTPRINTS[ref], [str(p["num"]) for p in sym.pins],
                     (x, y - top - G - 1.27), (x, y - top + rows * G + 1.27))
        for side, plist in (("L", left), ("R", right)):
            for i, (_num, _name, n) in enumerate(plist):
                px = x - hw - G if side == "L" else x + hw + G
                sheet.pin_net(px, y - (top - i * G), side, n)

    for ref, (x, y) in TWO_PLACE.items():
        _r, kind, value, _x, _y, n1, n2 = T[ref]
        lib_name = {"R": "R", "C": "C", "CP": "CP", "D": "D_Schottky"}[kind]
        if lib_name not in libs:
            libs[lib_name] = two_symbol(kind)
        nums = ["2", "1"] if kind == "D" else ["1", "2"]
        sheet.symbol(f"{LIB}:{lib_name}", ref, value, x, y, FOOTPRINTS[kind], nums,
                     (x - 3.81, y - 2.54), (x + 3.81, y - 2.54))
        sheet.pin_net(x - 5.08, y, "L", n1)
        sheet.pin_net(x + 5.08, y, "R", n2)

    libs["2N3904"] = npn_symbol()
    for ref, (x, y) in Q_PLACE.items():
        _r, _v, _x, _y, _w, left, right, _note = B[ref]
        pins = {name: n for _num, name, n in left + right}
        sheet.symbol(f"{LIB}:2N3904", ref, "2N3904", x, y, FOOTPRINTS["Q"], ["1", "2", "3"],
                     (x + 8.89, y - 1.27), (x + 8.89, y + 1.27))
        sheet.pin_net(x - 5.08, y, "L", pins["B"])
        sheet.pin_net(x + 2.54, y - 5.08, "U", pins["C"])
        sheet.pin_net(x + 2.54, y + 5.08, "D", pins["E"])

    # Power: one power symbol per net, tied by wire to a label of the same name,
    # and a PWR_FLAG where nothing on the board drives the net.
    x0, y = POWER_PLACE
    flags = 0
    for i, n in enumerate(["+5V", "+3V3", "VSYS", "GND"]):
        yy = y + i * 10.16
        sym_y = yy
        lib_id = f"{LIB}:VSYS" if n == "VSYS" else f"power:{n}"
        sheet.symbol(lib_id, f"#PWR0{i + 1}", n, x0, sym_y, "", ["1"],
                     (x0, sym_y + 6.35), (x0 - 2.54, sym_y - 3.81) if n != "GND" else (x0, sym_y + 3.81),
                     in_bom=False, hide_ref=True)
        sheet.wire(x0, yy, x0 + 5.08, yy)
        if n in FLAGGED:
            flags += 1
            sheet.symbol("power:PWR_FLAG", f"#FLG0{flags}", "PWR_FLAG", x0 + 5.08, yy, "", ["1"],
                         (x0 + 5.08, yy - 5.08), (x0 + 5.08, yy - 3.81), in_bom=False, hide_ref=True)
        sheet.wire(x0 + 5.08, yy, x0 + 10.16, yy)
        sheet.label(x0 + 10.16, yy, n, "R")
    sheet.text(x0 - 2.54, y - 10.16, "Power nets. PWR_FLAG: driven from off the board\n"
                                     "(the C64's +5 V, and VSYS through D1).")

    for x, y, s in NOTES:
        sheet.text(x, y, s)
    return sheet, libs


def write_schematic(dest, sheet, libs):
    power = power_symbols()
    vsys = power.pop("VSYS")
    lib_syms = [s.lib(f"{LIB}:") for s in libs.values()]
    lib_syms.append(vsys.replace('(symbol "VSYS"', f'(symbol "{LIB}:VSYS"', 1))
    body = "\n".join(sheet.items)
    text = (
        f"(kicad_sch (version 20260306) (generator \"c64-copro\") (generator_version \"10.0\")\n"
        f"(uuid {q(sheet.root)})\n(paper \"A3\")\n"
        f"(title_block (title \"c64-copro cartridge: Pico 2 prototype\") (date \"2026-12-20\") "
        f"(rev \"A\") (comment 1 \"Generated by tools/gen_kicad.py from tools/gen_schematic.py\") "
        f"(comment 2 \"Through-hole parts. C64 side 5 V, Pico side 3.3 V\"))\n"
        f"(lib_symbols\n" + "\n".join(lib_syms + list(power.values())) + ")\n"
        f"{body}\n"
        f"(sheet_instances (path \"/\" (page \"1\")))\n(embedded_fonts no))\n")
    (dest / f"{PROJECT}.kicad_sch").write_text(text)

    lib_text = "(kicad_symbol_lib (version 20251024) (generator \"c64-copro\")\n" + "\n".join(
        [s.lib("") for s in libs.values()] + [vsys]) + ")\n"
    (dest / f"{PROJECT}.kicad_sym").write_text(lib_text)
    (dest / "sym-lib-table").write_text(
        f'(sym_lib_table (version 7)\n  (lib (name "{LIB}") (type "KiCad") '
        f'(uri "${{KIPRJMOD}}/{PROJECT}.kicad_sym") (options "") (descr "c64-copro parts")))\n')
    (dest / "fp-lib-table").write_text(
        f'(fp_lib_table (version 7)\n  (lib (name "{LIB}") (type "KiCad") '
        f'(uri "${{KIPRJMOD}}/{PROJECT}.pretty") (options "") (descr "c64-copro footprints")))\n')


# ------------------------------------------------------------ project

TEMPLATE_PRO = Path("/Applications/KiCad/KiCad.app/Contents/SharedSupport/template/"
                    "Arduino_Mega/Arduino_Mega.kicad_pro")


def write_project(dest):
    """The project file, from a KiCad template: design rules and net classes
    any cheap two-layer PCB service can make."""
    import json
    pro = json.loads(TEMPLATE_PRO.read_text())
    pro["meta"]["filename"] = f"{PROJECT}.kicad_pro"
    pro["boards"], pro["sheets"] = [], [[u("root"), "Root"]]
    pro["text_variables"] = {}
    ds = pro["board"]["design_settings"]
    ds["rules"].update({"min_clearance": 0.2, "min_track_width": 0.15, "min_resolved_spokes": 1, "min_copper_edge_clearance": 0.3,
                        "min_through_hole_diameter": 0.3, "min_via_diameter": 0.6,
                        "min_via_annular_width": 0.13, "min_hole_to_hole": 0.25})
    for rule in ("silk_overlap", "silk_over_copper", "silk_edge_clearance"):
        ds["rule_severities"][rule] = "warning"     # cosmetic; the fab clips silk at pads
    ds["track_widths"], ds["via_dimensions"] = [0.0, 0.3, 0.6], [{"diameter": 0.0, "drill": 0.0},
                                                                {"diameter": 0.8, "drill": 0.4}]
    default = dict(pro["net_settings"]["classes"][0])
    default.update({"clearance": 0.25, "track_width": 0.3, "via_diameter": 0.8, "via_drill": 0.4})
    power = dict(default, name="Power", track_width=0.6, priority=0)
    pro["net_settings"]["classes"] = [default, power]
    pro["net_settings"]["netclass_patterns"] = [{"netclass": "Power", "pattern": n}
                                                for n in sorted(POWER_NETS)]
    (dest / f"{PROJECT}.kicad_pro").write_text(json.dumps(pro, indent=2) + "\n")


# ------------------------------------------------------------ check

DIODE_PADS = {"A": "2", "K": "1"}     # KiCad diode footprints: pad 1 is the cathode


def expected_nets():
    out = {}
    for n, pins in net.nets().items():
        out[kicad_net(n)] = {(r, DIODE_PADS.get(str(p), str(p)) if r.startswith("D") else str(p))
                             for r, p, _nm in pins}
    return out


def kicad_nets(xml_path):
    root = ET.parse(xml_path).getroot()
    out = {}
    for n in root.iter("net"):
        nodes = {(nd.get("ref"), nd.get("pin")) for nd in n.iter("node")
                 if not nd.get("ref").startswith("#")}
        if nodes and not n.get("name").startswith("unconnected-"):
            out[n.get("name")] = nodes
    return out


def check(dest):
    sch = dest / f"{PROJECT}.kicad_sch"
    xml = dest / f"{PROJECT}.net.xml"
    subprocess.run(["kicad-cli", "sch", "export", "netlist", "--format", "kicadxml",
                    "-o", str(xml), str(sch)], check=True, capture_output=True)
    got, want = kicad_nets(xml), expected_nets()
    bad = []
    for n in sorted(set(got) | set(want)):
        if got.get(n) != want.get(n):
            bad.append(f"{n}: schematic {sorted(got.get(n, []))} netlist {sorted(want.get(n, []))}")
    if bad:
        sys.exit("schematic and netlist differ:\n  " + "\n  ".join(bad))
    print(f"schematic matches the netlist: {len(got)} nets")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    dest = Path(sys.argv[1])
    dest.mkdir(parents=True, exist_ok=True)
    sheet, libs = build_sheet()
    write_schematic(dest, sheet, libs)
    write_project(dest)
    check(dest)


if __name__ == "__main__":
    main()
