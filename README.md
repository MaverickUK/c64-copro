# c64-copro

A maths coprocessor cartridge for the Commodore 64, starting with a
Wolfenstein-style raycaster. The coprocessor sits in the I/O1 area
($DE00–$DEFF) and does only the heavy maths. The C64 runs the game.

<p>
<img src="docs/start.png" width="32%" alt="Start position: corridor with the end wall ahead">
<img src="docs/pillars.png" width="32%" alt="Pillar room">
<img src="docs/corridor.png" width="32%" alt="Long corridor">
</p>

Screenshots are from VICE with the emulated cartridge.

## Who does what

| C64 (6510) | Coprocessor |
|---|---|
| Owns the map and sends it to the coprocessor at start-up | Keeps a copy of the map |
| Reads the joystick, moves the player, checks collisions | — |
| Each frame: sends position and angle, starts a cast | Casts 40 rays (grid DDA), one per screen column |
| Reads back 40 distances and wall sides | Returns perpendicular distance (8.8 tiles) and side per column |
| Turns distance into wall height (lookup tables) | — |
| Draws the screen, double-buffered | — |

### Timing (VICE, PAL)

| | C64 cycles |
|---|---|
| One frame | 19,656 |
| Work per frame (send, wait for the cast, read, draw, input) | 12,950–13,700 |
| Free for game logic | about 6,000 (30%) |

It runs locked at **50 fps**. The emulated cast takes 400 cycles (`-coprocycles`), a guess at what the RP2350 will need. The time on the C64 is almost all drawing.

## How the screen works

The screen is 40×25 characters in **extended background colour mode (ECM)**. Bits 6–7 of each screen code choose one of four background colours: ceiling, floor, lit wall and dark wall. Fifteen custom characters fill the top or bottom 1–7 pixel rows of a cell. Their pixels take the colour-RAM colour, which is set once at start-up to the ceiling colour on the top 13 rows and the floor colour below.

So a wall's top edge is a "top k rows" character over a wall background, and its bottom edge a "bottom k rows" one. Walls get full **200-pixel vertical precision**, horizontal resolution is 40 columns, and the colour RAM is **never written** during play. That means both screens ($0400 and $3C00) can be double-buffered with no colour tearing.

Each column is drawn by unrolled code: 25 × `LDA rows+r*101,Y / STA screen+r*40,X`. Y is the half wall height (0–100), which the C64 looks up from the distance in two 256-byte tables: 1/64-tile steps under 4 tiles, 1/16-tile steps up to 16.

## Register map (protocol version 1)

Offsets from $DE00. The details are in [`core/copro_core.h`](core/copro_core.h).

| Offset | R/W | Meaning |
|---|---|---|
| $00–$01 | W | Player X, 8.8 fixed point, in tiles |
| $02–$03 | W | Player Y, 8.8 |
| $04 | W | Angle: 0–255 is a full turn; 0 = +X (east), 64 = +Y (south) |
| $08 | RW | Map address (16×16 map, index = y×16 + x) |
| $09 | RW | Map data; a write stores the byte and moves to the next address |
| $0D | R | Signature $A5 |
| $0E | R | Protocol version |
| $0F | W | Command: $01 = cast |
| $0F | R | Status: bit 7 set while busy |
| $80–$A7 | R | Distance low byte, per column |
| $A8–$CF | R | Distance high byte, per column |
| $D0–$F7 | R | Tile id (bits 0–6); bit 7 set if the ray hit a Y-facing side |

## Layout

| Path | What it is |
|---|---|
| `core/` | The coprocessor's logic, portable C. The same file goes into VICE now and the RP2350 firmware later |
| `vice/` | VICE cartridge model (`copro_cart.c`) and `apply.sh`, which adds it to a VICE 3.10 source tree |
| `c64/` | The 6502 program (`raycast.asm`, 64tass) and `gen_tables.py`, which builds its lookup tables and characters |
| `tools/vice_probe.py` | Runs the demo build in headless VICE through the remote monitor, times each frame and takes screenshots |

## Building

You need [64tass](https://sourceforge.net/projects/tass64/) and Python 3.

```sh
make                     # c64/raycast.prg
```

### VICE with the coprocessor

The cartridge isn't part of VICE, so build VICE 3.10 from source with it added. These are the usual VICE build steps (GTK3 UI) with one extra command:

```sh
tar xzf vice-3.10.tar.gz
c64-copro/vice/apply.sh vice-3.10     # add the cartridge
cd vice-3.10
./autogen.sh                          # Makefile.am changed
./configure                           # add --enable-headlessui for no UI
make -j8
```

`apply.sh` also fixes a VICE 3.10 crash. When colour logging is on and stdout isn't a terminal, VICE crashes at startup (a NULL `strlen` in `log.c`).

Then run:

```sh
make run VICE=/path/to/vice-3.10/src/x64sc
# same as: x64sc -copro -autostart c64/raycast.prg
```

Controls: **joystick in port 2**. Up and down walk; left and right turn. In VICE, map a keyset or the numeric keypad to port 2 under *Settings → Input devices → Joystick*.

Without `-copro`, the program prints "no coprocessor at $de00".

Options:

- `-coprocycles <n>`: how many C64 cycles a cast reports busy (default 400). Use it to see how the game copes with a slower coprocessor.
- Monitor: `io de00` shows the coprocessor's position, angle and busy state.

### Demo build and measurements

```sh
64tass -C -a -B -I c64 -D DEMO=1 -L c64/raycast-demo.lst -o c64/raycast-demo.prg c64/raycast.asm
tools/vice_probe.py /path/to/x64sc c64/raycast-demo.prg c64/raycast-demo.lst /tmp/shots
```

`DEMO=1` replays a scripted walk instead of reading the joystick.

## Next steps

- **Textures:** use the tile id to pick patterned characters per wall type.
- **Enemies and objects as hardware sprites:** the coprocessor returns screen X, scale and depth; the C64 positions and clips the sprites against the wall depths.
- **Doors and a HUD**, using the spare 30% of each frame.
- **Overlap:** start the next cast before drawing, with results double-buffered on the coprocessor.
- **Real hardware:** RP2350 firmware around `core/`, with PIO following the bus and 74LVC245 level shifters.
