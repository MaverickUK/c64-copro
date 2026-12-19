#!/usr/bin/env python3
"""Run the DEMO build in headless VICE and measure it through the remote monitor.

Times one frame (game steps, cast, draw, sprites; then the wait for the
flip) with the monitor's stopwatch at intervals along the demo walk, and
saves a screenshot at each.

usage: tools/vice_probe.py /path/to/x64sc c64/raycast-demo.prg c64/raycast-demo.lst OUTDIR
"""
import re
import socket
import subprocess
import sys
import time

x64sc, prg, lst, outdir = sys.argv[1:5]
PORT = 6510

labels = {}
for line in open(lst):
    m = re.match(r"\.([0-9a-f]{4})\s+(\w+)\s*$", line)
    if m:
        labels[m.group(2)] = int(m.group(1), 16)
mainloop, flip = labels.get("frame_start"), labels.get("frame_done")
assert mainloop and flip, "frame_start / frame_done not found in listing"

vice = subprocess.Popen(
    [x64sc, "-default", "-sounddev", "dummy", "-copro",
     "-autostartprgmode", "1", "-autostart", prg,
     "-remotemonitor", "-remotemonitoraddress", f"ip4://127.0.0.1:{PORT}"],
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

for _ in range(100):
    try:
        sock = socket.create_connection(("127.0.0.1", PORT))
        break
    except OSError:
        time.sleep(0.1)
sock.settimeout(60)
PROMPT = re.compile(rb"\(C:\$[0-9a-f]{4}\) $")


def cmd(text):
    sock.sendall(text.encode() + b"\n")
    buf = b""
    while not PROMPT.search(buf):
        buf += sock.recv(65536)
    return buf.decode(errors="replace")


def hit_mainloop():
    """Continue until the next pass of the main loop."""
    return cmd("x")


cmd("")                                    # stops the machine at a prompt
cmd(f"break exec ${mainloop:04x}")
cmd(f"break exec ${flip:04x}")
cmd("disable 2")
hit_mainloop()                             # program has started
frame_cycles = []
works = []
for step in range(9):
    # work = frame start to frame done (excludes waiting for the flip)
    cmd("enable 2")
    cmd("sw reset")
    hit_mainloop()                 # stops at flip
    work = int(re.findall(r"\d+", cmd("sw").split("(C:")[0])[-1])
    cmd("disable 2")
    hit_mainloop()                 # back at the top of the loop
    works.append(work)
    cmd("sw reset")
    hit_mainloop()
    sw = cmd("sw")
    nums = re.findall(r"\d+", sw.split("(C:")[0])
    cyc = int(nums[-1]) if nums else None
    mem = cmd("m $0010 $0015")
    frame_cycles.append(cyc)
    cmd(f'screenshot "{outdir}/walk{step}.png" 2')
    print(f"step {step}: work {work}, loop {cyc} cycles | zp $10-$15: {mem.splitlines()[0][:60]}")
    # skip ahead along the walk: disable the breakpoint, run, re-enable
    cmd("disable 1")
    cmd("disable 2")
    sock.sendall(b"x\n")
    time.sleep(0.6)
    cmd("")
    cmd("enable 1")
    hit_mainloop()

sock.sendall(b"quit\n")
time.sleep(0.5)
vice.kill()
print(f"work per frame (game steps + cast wait + draw + sprites): min {min(works)}, max {max(works)} cycles")
good = [c for c in frame_cycles if c]
if good:
    avg = sum(good) / len(good)
    print(f"average main loop: {avg:.0f} cycles = {985248 / avg:.1f} frames/s on PAL "
          f"({avg / 19656:.2f} PAL frames)")
