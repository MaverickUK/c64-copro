"""Build the cartridge PCB from the KiCad netlist that tools/gen_kicad.py
exports from the schematic. Runs in KiCad's own Python (it needs pcbnew):

    $KICAD_PYTHON tools/kicad_board.py docs/hardware/kicad

KICAD_PYTHON on macOS:
/Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3

It places every part, draws the board outline and the C64 edge connector,
adds ground fills and writes c64-copro.kicad_pcb, plus c64-copro.dsn for
Freerouting. If Freerouting's result, c64-copro.ses, is there, it imports
the tracks too and fills the ground.

Running it again rebuilds the board from scratch: changes made to the board
in KiCad are lost.
"""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import pcbnew

PROJECT = "c64-copro"
STOCK = Path("/Applications/KiCad/KiCad.app/Contents/SharedSupport/footprints")

# Board: 58.42 mm wide, as wide as the C64's cartridge slot allows; edge
# fingers along the bottom. Coordinates below are from the top-left corner.
W, H = 58.42, 96.0
X0, Y0 = 100.0, 100.0
FINGER_PITCH, FINGER_W, FINGER_LEN, FINGER_GAP = 2.54, 1.524, 7.5, 0.5
KEEP_CLEAR = 9.0     # no parts or ground fill this close to the edge fingers

TOP_ROW = [str(n) for n in range(1, 23)]
BOTTOM_ROW = list("ABCDEFHJKLMNPRSTUVWXYZ")

# ref: (x, y, rotation in degrees), footprint origin (pin 1) from the top-left corner
PLACE = {
    "A1": (2.5, 22.0, 90),           # Pico 2, USB to the left edge
    "D1": (2.5, 27.0, 0),
    "C5": (2.5, 32.5, 0),
    "C6": (8.5, 32.5, 0),
    "R9": (43.5, 34.12, 90),
    "Q1": (42.5, 41.5, 0),
    "Q2": (51.5, 41.5, 0),
    "U2": (4.5, 52.0, 0),            # control in
    "U4": (18.5, 52.0, 0),           # NAND
    "U3": (32.5, 52.0, 0),           # data
    "U1": (46.5, 52.0, 0),           # address in
}
for i in range(8):
    PLACE[f"R{i + 1}"] = (17.0 + 3.2 * i, 34.12, 90)
for i in range(4):
    PLACE[f"R{10 + i}"] = (27.5 + 3.2 * i, 44.5, 90)
for i, dip in enumerate(("U1", "U2", "U3", "U4")):
    dx, dy, _r = PLACE[dip]
    PLACE[f"C{i + 1}"] = (dx + 3.5, dy - 4.0, 0)


def mm(x, y):
    return pcbnew.VECTOR2I_MM(X0 + x, Y0 + y)


def edge_footprint_text():
    """The C64 expansion port as card-edge fingers. Origin: the board edge, at
    the left end; the board is above (negative y)."""
    yc = -(FINGER_GAP + FINGER_LEN / 2)
    pads = []
    for side, names, layers in (("F", TOP_ROW, '"F.Cu" "F.Mask"'), ("B", BOTTOM_ROW, '"B.Cu" "B.Mask"')):
        for i, n in enumerate(names):
            x = FINGER_PITCH * (i + 1)
            pads.append(f'  (pad "{n}" smd rect (at {x:.3f} {yc:.3f}) (size {FINGER_W} {FINGER_LEN}) '
                        f'(layers {layers}))')
    font = "(effects (font (size 1 1) (thickness 0.15)))"
    return f"""(footprint "C64_Cartridge_Edge" (version 20240108) (generator "c64-copro") (layer "F.Cu")
  (descr "Commodore 64 expansion port: 2x22 card-edge fingers, 2.54 mm pitch, on a 58.42 mm wide 1.6 mm board. Top row 1-22 on F.Cu, bottom row A-Z on B.Cu. Order gold fingers (ENIG or hard gold) with a bevelled edge.")
  (tags "C64 Commodore cartridge expansion port edge")
  (attr smd)
  (property "Reference" "J1" (at {W / 2:.2f} -9.5 0) (layer "F.SilkS") (hide yes) {font})
  (property "Value" "C64_Cartridge_Edge" (at {W / 2:.2f} -11 0) (layer "F.Fab") {font})
  (fp_line (start 0 0) (end {W} 0) (stroke (width 0.1) (type solid)) (layer "F.Fab"))
  (fp_rect (start 0 0) (end {W} -{KEEP_CLEAR}) (stroke (width 0.05) (type solid)) (fill no) (layer "F.CrtYd"))
  (fp_text user "1" (at 2.54 -9.2 0) (layer "F.SilkS") {font})
  (fp_text user "22" (at {FINGER_PITCH * 22:.2f} -9.2 0) (layer "F.SilkS") {font})
  (fp_text user "A" (at 2.54 -9.2 0) (layer "B.SilkS") (effects (font (size 1 1) (thickness 0.15)) (justify mirror)))
  (fp_text user "Z" (at {FINGER_PITCH * 22:.2f} -9.2 0) (layer "B.SilkS") (effects (font (size 1 1) (thickness 0.15)) (justify mirror)))
{chr(10).join(pads)}
)
"""


def read_netlist(path):
    root = ET.parse(path).getroot()
    comps = {}
    for c in root.iter("comp"):
        ref = c.get("ref")
        if not ref.startswith("#"):
            comps[ref] = (c.findtext("value"), c.findtext("footprint"))
    pads = {}
    for n in root.iter("net"):
        for nd in n.iter("node"):
            if not nd.get("ref").startswith("#"):
                pads[(nd.get("ref"), nd.get("pin"))] = n.get("name")
    return comps, pads


def load_footprint(dest, fpid):
    lib, name = fpid.split(":")
    path = dest / f"{PROJECT}.pretty" if lib == PROJECT else STOCK / f"{lib}.pretty"
    fp = pcbnew.FootprintLoad(str(path), name)
    if fp is None:
        sys.exit(f"footprint not found: {fpid}")
    fp.SetFPID(pcbnew.LIB_ID(lib, name))
    return fp


def segment(board, layer, x1, y1, x2, y2, width=0.1):
    s = pcbnew.PCB_SHAPE(board)
    s.SetShape(pcbnew.SHAPE_T_SEGMENT)
    s.SetStart(mm(x1, y1))
    s.SetEnd(mm(x2, y2))
    s.SetLayer(layer)
    s.SetWidth(pcbnew.FromMM(width))
    board.Add(s)


def text(board, layer, x, y, s, size=1.0, mirror=False):
    t = pcbnew.PCB_TEXT(board)
    t.SetText(s)
    t.SetPosition(mm(x, y))
    t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I_MM(size, size))
    t.SetTextThickness(pcbnew.FromMM(size * 0.15))
    t.SetMirrored(mirror)
    board.Add(t)


def ground_fill(board, net, layer):
    z = pcbnew.ZONE(board)
    z.SetLayer(layer)
    z.SetNet(net)
    o = z.Outline()
    o.NewOutline()
    for x, y in ((0.3, 0.3), (W - 0.3, 0.3), (W - 0.3, H - KEEP_CLEAR), (0.3, H - KEEP_CLEAR)):
        o.Append(pcbnew.FromMM(X0 + x), pcbnew.FromMM(Y0 + y))
    z.SetLocalClearance(pcbnew.FromMM(0.3))
    z.SetMinThickness(pcbnew.FromMM(0.25))
    z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL)
    z.SetThermalReliefGap(pcbnew.FromMM(0.5))
    z.SetThermalReliefSpokeWidth(pcbnew.FromMM(0.5))
    z.SetAssignedPriority(0)
    board.Add(z)


def build(dest):
    (dest / f"{PROJECT}.pretty").mkdir(exist_ok=True)
    (dest / f"{PROJECT}.pretty" / "C64_Cartridge_Edge.kicad_mod").write_text(edge_footprint_text())

    comps, pads = read_netlist(dest / f"{PROJECT}.net.xml")
    board = pcbnew.BOARD()
    board.SetCopperLayerCount(2)
    nets = {}
    for name in sorted(set(pads.values())):
        ni = pcbnew.NETINFO_ITEM(board, name)
        board.Add(ni)
        nets[name] = ni

    for ref, (value, fpid) in sorted(comps.items()):
        fp = load_footprint(dest, fpid)
        fp.SetReference(ref)
        fp.SetValue(value)
        board.Add(fp)
        if ref == "J1":
            fp.SetPosition(mm(0, H))
        else:
            x, y, rot = PLACE[ref]
            fp.SetPosition(mm(x, y))
            fp.SetOrientationDegrees(rot)
        for pad in fp.Pads():
            name = pads.get((ref, pad.GetNumber()))
            if name:
                pad.SetNet(nets[name])

    for (x1, y1), (x2, y2) in (((0, 0), (W, 0)), ((W, 0), (W, H)), ((W, H), (0, H)), ((0, H), (0, 0))):
        segment(board, pcbnew.Edge_Cuts, x1, y1, x2, y2, 0.1)

    text(board, pcbnew.F_SilkS, 9.0, 40.0, "c64-copro\nrev A", 1.2)
    text(board, pcbnew.F_SilkS, W / 2, 83.0, "THIS SIDE UP", 1.0)
    text(board, pcbnew.B_SilkS, W / 2, 83.0, "c64-copro: Pico 2 coprocessor cartridge", 1.0, mirror=True)

    gnd = nets["GND"]
    ground_fill(board, gnd, pcbnew.F_Cu)
    ground_fill(board, gnd, pcbnew.B_Cu)
    return board


def route(dest):
    """Export for Freerouting and, if its result is there, import the tracks.
    Runs in its own process, so the board loads with the project's net
    classes (track widths) rather than the defaults SaveBoard left in memory."""
    pcb = dest / f"{PROJECT}.kicad_pcb"
    board = pcbnew.LoadBoard(str(pcb))
    board.SynchronizeNetsAndNetClasses(True)
    pcbnew.ExportSpecctraDSN(board, str(dest / f"{PROJECT}.dsn"))
    ses = dest / f"{PROJECT}.ses"
    if ses.exists():
        if not pcbnew.ImportSpecctraSES(board, str(ses)):
            sys.exit(f"could not import {ses}")
        pcbnew.ZONE_FILLER(board).Fill(board.Zones())
        pcbnew.SaveBoard(str(pcb), board)
    return ses.exists()


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--route":
        sys.exit(0 if route(Path(sys.argv[2])) else 3)
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    import subprocess
    dest = Path(sys.argv[1]).resolve()
    pro = dest / f"{PROJECT}.kicad_pro"
    pro_text = pro.read_text()          # SaveBoard rewrites it; keep ours
    pcb = dest / f"{PROJECT}.kicad_pcb"
    pcbnew.SaveBoard(str(pcb), build(dest))
    pro.write_text(pro_text)
    r = subprocess.run([sys.executable, __file__, "--route", str(dest)])
    pro.write_text(pro_text)
    if r.returncode not in (0, 3):
        sys.exit(r.returncode)
    print(f"wrote {pcb} ({'routed' if r.returncode == 0 else 'not routed'}) and {PROJECT}.dsn")


if __name__ == "__main__":
    main()
