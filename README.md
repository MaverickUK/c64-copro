# c64-copro

A maths coprocessor cartridge for the Commodore 64, and a first-person game engine that uses it. The coprocessor sits in the I/O1 area ($DE00–$DEFF) and does only the heavy maths. The C64 runs the game.

<p>
<img src="docs/door.png" width="24%" alt="Corridor with a door at the end">
<img src="docs/door-open.png" width="24%" alt="A door sliding open, close up">
<img src="docs/drone.png" width="24%" alt="A drone in the next room">
<img src="docs/drone-hit.png" width="24%" alt="A drone flashing as it is destroyed">
</p>

Screenshots are from VICE with the emulated cartridge, running the scripted demo build.

## What's in it

- **Walls** at full 200-pixel vertical precision, lit and shaded by side.
- **Sliding doors.** Fire opens the door in front of you. A door opens in about 0.85 s, stays open for 4.3 s, closes, and reopens if anything is standing in it.
- **Enemies (placeholder: hovering drones),** drawn with hardware sprites. They're scaled from nine pre-drawn sizes plus the VIC-II's 2× expansion, sorted so nearer ones draw in front, and hidden when a wall is nearer at their centre.
- **Enemy behaviour:** idle until they see you, then chase, going round obstacles and opening doors. Fire shoots the nearest enemy under the crosshair.
- Runs at a steady **50 fps** on PAL.

Wolf3D's source code (id Software, 1995) was used **as a reference** for the mechanics: door timings and blocking (`WL_ACT1.C`), and stand/chase states and trying another direction when blocked (`WL_ACT2.C`, `WL_STATE.C`). None of its code, art, levels or other data is included. The implementation here is new 6502 and C.

## Who does what

| C64 (6510) | Coprocessor |
|---|---|
| Owns the map, doors and enemies | Keeps a copy of the map |
| Joystick, player movement, collision | — |
| Door timers; enemy behaviour, movement and collision | — |
| Each frame: sends player position, door openings and enemy positions; starts the work | Casts 40 rays with sliding doors; transforms the enemies into screen space; checks line of sight to each |
| Turns distances into wall and sprite sizes, sorts and hides sprites, draws the screen | — |

### Timing (VICE, PAL)

| | C64 cycles |
|---|---|
| One frame | 19,656 |
| Work per frame (input, doors, AI, sending, casting, drawing, sprites) | 15,300–16,600 |
| Free | about 3,000 (15%) |

The emulated coprocessor reports busy for 400 cycles per command (`-coprocycles`). That's a guess at RP2350 speed, not a measurement.

## How the screen works

The screen is 40×25 characters in **extended background colour mode (ECM)**. Bits 6–7 of each screen code choose one of four background colours: ceiling, floor, lit wall and dark wall. Fifteen custom characters fill the top or bottom 1–7 pixel rows of a cell. Their pixels take the colour-RAM colour, which is set once at start-up to the ceiling colour on the top 13 rows and the floor colour below. A sixteenth character draws the seams on doors.

So walls have full **200-pixel vertical precision**, horizontal resolution is 40 columns, and the colour RAM is **never written** during play. That means both screens ($0400 and $3C00) can be double-buffered with no colour tearing. Sprite positions are kept in shadow registers and applied during the screen swap, so sprites and walls always change on the same frame.

Each column is drawn by unrolled code: 25 × `LDA rows+r*101,Y / STA screen+r*40,X`. Y is the half wall height (0–100), which the C64 looks up from the distance in two 256-byte tables. There are eight of these routines: screen A or B, lit or dark side, wall or door.

## Register map (protocol version 2)

Offsets from $DE00. The details are in [`core/copro_core.h`](core/copro_core.h).

| Offset | R/W | Meaning |
|---|---|---|
| $00–$01 | W | Player X, 8.8 fixed point, in tiles |
| $02–$03 | W | Player Y, 8.8 |
| $04 | W | Angle: 0–255 is a full turn; 0 = +X (east), 64 = +Y (south) |
| $06 | W | Number of objects (0–8) |
| $08 | RW | Map address (16×16 map, index = y×16 + x) |
| $09 | RW | Map data; a write stores the byte and moves to the next address |
| $0D | R | Signature $A5 |
| $0E | R | Protocol version (2) |
| $0F | W | Command: $01 = cast and transform |
| $0F | R | Status: bit 7 set while busy |
| $10–$1F | W | How far doors 0–15 are open: 0 closed … 255 fully open |
| $20–$3F | W | Objects 0–7: X lo, X hi, Y lo, Y hi (8.8 tiles) |
| $40–$4F | R | Object screen X, low then high bytes (signed pixels; 0–319 is on screen) |
| $50–$5F | R | Object depth, low then high bytes (8.8 tiles along the view) |
| $60–$67 | R | Object flags: bit 7 = in front of the camera; bit 6 = clear line of sight from the player |
| $80–$CF | R | Per column: wall distance, low then high bytes (8.8 tiles) |
| $D0–$F7 | R | Per column: map tile hit (bits 0–6); bit 7 set for a Y-facing side |

**Map tiles:**
- 0: empty
- $01–$3F: wall
- $40–$4F: doors 0–15 that you walk through east–west
- $50–$5F: doors 0–15 that you walk through north–south

A door sits in the middle of its tile and slides sideways as it opens.

## Layout

| Path | What it is |
|---|---|
| `core/` | The coprocessor's logic, portable C. The same file goes into VICE now and the RP2350 firmware later |
| `tests/test_core.c` | Host tests for the core: doors, object transform, line of sight (`make test`) |
| `vice/` | VICE cartridge model (`copro_cart.c`) and `apply.sh`, which adds it to a VICE 3.10 source tree |
| `c64/raycast.asm` | The game (64tass) |
| `c64/gen_tables.py` | Builds the lookup tables, characters and drone sprite frames |
| `tools/vice_probe.py` | Runs the demo build in headless VICE through the remote monitor, times each frame and takes screenshots |

**Memory:**
- **VIC bank 0:** screen A at $0400, sprite frames at $3000, characters at $3800, screen B at $3C00.
- **Code and tables:** from $4000.

## Building

You need [64tass](https://sourceforge.net/projects/tass64/) and Python 3.

```sh
make                     # c64/raycast.prg
make test                # coprocessor core tests (needs a C compiler)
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

After changing anything in `core/` or `vice/`:
1. Run `apply.sh` again.
2. Run `make` at the top of the VICE tree. In `src/`, `make x64sc` alone relinks without rebuilding the cartridge library.

`apply.sh` also fixes a VICE 3.10 crash. When colour logging is on and stdout isn't a terminal, VICE crashes at startup (a NULL `strlen` in `log.c`).

Then run:

```sh
make run VICE=/path/to/vice-3.10/src/x64sc
# same as: x64sc -copro -autostart c64/raycast.prg
```

**Controls:** joystick in port 2.
- Up and down: walk.
- Left and right: turn.
- Fire: open a door in front of you, or shoot.

In VICE, map a keyset or the numeric keypad to port 2 under *Settings → Input devices → Joystick*.

Without `-copro`, or with an older cartridge, the program prints "no coprocessor (protocol 2) at $de00".

### Demo build and measurements

```sh
64tass -C -a -B -I c64 -D DEMO=1 -L c64/raycast-demo.lst -o c64/raycast-demo.prg c64/raycast.asm
tools/vice_probe.py /path/to/x64sc c64/raycast-demo.prg c64/raycast-demo.lst /tmp/shots
```

`DEMO=1` replays a scripted walk instead of reading the joystick. It goes through a door into the next room and shoots the drones that come after you.

## Known limits

- **Sprite size:** enemies are 0.4 tiles tall and stop growing at 42 pixels, which they reach at about 2 tiles away. Bigger, closer enemies would need several sprites combined per enemy.
- **Hiding behind walls:** a sprite is hidden or shown as a whole, depending on the wall in its centre column. It can't be partly hidden behind a wall edge.
- **Enemies don't attack yet.** There is no player health or HUD.
- **Map size:** maps are 16×16.

## Next steps

- **Your theme:** walls, doors, enemy art, colours and name.
- **Gameplay:** enemy attacks, player health and ammo, pickups, and a HUD on a raster split.
- **Bigger maps and levels:** 64×64 maps with an object layer.
- **More from the engine:** textured walls by tile type, push-walls, SID sound effects and music.
- **Real hardware:** RP2350 firmware around `core/`, with PIO following the bus and 74LVC245 level shifters.
