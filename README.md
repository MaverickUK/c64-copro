# c64-copro

A maths coprocessor cartridge for the Commodore 64, and a first-person game engine that uses it. The coprocessor sits in the I/O areas ($DE00–$DFFF) and does only the heavy maths. The C64 runs the game.

<p>
<img src="docs/corridor.png" width="32%" alt="Stone corridor with hull-plate walls on the right">
<img src="docs/door.png" width="32%" alt="A sliding door with hazard stripes, half open">
<img src="docs/cyborg.png" width="32%" alt="Firing the gun at a cyborg in a stone corridor">
<img src="docs/cyborg-close.png" width="32%" alt="One cyborg half hidden behind a green pillar, another close up">
<img src="docs/pickup.png" width="32%" alt="A medkit on the floor of a stone corridor">
<img src="docs/exit.png" width="32%" alt="The white and cyan exit switch, with the exit reached message">
<img src="docs/explosion.png" width="32%" alt="A cyborg exploding in sparks while a plasma bolt flies in from the left">
<img src="docs/fog.png" width="32%" alt="A long corridor whose walls fade from bright blue to dark blue to grey with distance">
<img src="docs/flash.png" width="32%" alt="The gun firing: the walls light up, the green pillar goes white and the cyborg is lit white">
</p>
<p>
<img src="docs/death.png" width="98%" alt="A cyborg dying in seven frames: hit, recoil, buckling, slumping, the wreck on the floor, then the explosion and the ammo drop left behind">
</p>

Screenshots are from VICE with the emulated cartridge, running the scripted demo build, except three scenes set up from the monitor: a cyborg cut off at a pillar's edge, a medkit, and the exit. [`docs/preview.mp4`](docs/preview.mp4) is a 19-second video of the demo, with its sound.

## What's in it

- **Texture-mapped walls** in multicolour bitmap mode: 32×32 textures, a texture and colour pair per tile type, and darker colours on Y-facing sides.
- **Sliding doors.** Fire opens the door in front of you. A door opens in about 0.85 s, stays open for 4.3 s, closes, and reopens if anything is standing in it.
- **Enemies: cyborgs** (original placeholder art), standing on the floor. Each is two multicolour hardware sprites stacked, so it can be up to 84 pixels tall. The coprocessor draws each cyborg's sprite image every frame at its exact size, and leaves out every pixel column where a wall or door is nearer, so a cyborg half behind a wall edge or a closing door is cut off cleanly. The C64 copies the images into sprite memory (126 bytes each) and places the sprites. Above 42 pixels the image is drawn at half resolution and the VIC-II's 2× expansion doubles it. They walk: the C64 picks the pose (stand, left leg up, stand, right leg up) as a cyborg actually moves, a new pose every 8 steps (about 0.16 s), and they stand still when they stop. Light grey armour and black joints are shared colours; the accent colour (visor, power core, shoulders, knees, arm cannon) shows the state: cyan idle, red hunting, yellow firing. Up to three cyborgs or pickups are drawn at once, nearest first (sprites 2–7). They stop coming nearer at 2 tiles, so they keep their full size on screen. A raster interrupt at the status bar points every sprite at a blank frame, so close cyborgs don't cover it.
- **Enemy behaviour:** idle until they see you, then chase, going round obstacles and opening doors.
- **Your gun**, a twin-rail blaster (original placeholder art) with light blue energy cells: sprites 0 and 1 side by side, Y-expanded, so it is 48×42 pixels in square 2×2 blocks, in front of everything. Firing kicks it down, flashes both rail tips and turns the cells yellow for 3 ticks, then a recoil frame; it bobs from side to side as you walk. It's hidden when you're destroyed.
- **Sound** on the SID, all of it run from the 50 Hz raster interrupt. Voices 1 and 2 play a looping original tune in A minor (sawtooth bass in 16ths, pulse-wave lead with a sweeping pulse width). Voice 3 plays the effects: your shot (noise), an empty click, a cyborg's zap, getting hit, a cyborg powering down as it falls, its explosion and a door. A more important effect cuts in over a less important one. The game asks for an effect by writing one byte; the interrupt does the rest.
- **Pickups and an exit.** Medkits (+25 health, left in place when you're at full health) and ammo crates (+10) lie around the level, and every cyborg destroyed leaves an ammo drop. You take one by walking within 3/8 of a tile of it; the border flashes yellow. The coprocessor draws them like the cyborgs, at their exact size and clipped against walls; the C64 decides which to show (the two map pickups nearest you, plus any drops) and does all the collecting. The exit is a white and cyan switch panel in the far room: face it and press fire.
- **Combat.** Fire shoots the nearest enemy under the crosshair, unless a wall is in the way, using one round of ammo. A destroyed cyborg leaves an ammo drop (4 rounds). Cyborgs shoot back when they can see you and are within 8 tiles, after a short reaction time and then every 0.8–2.1 s: a plasma bolt that flies at about 6 tiles a second, so you can sidestep it. Nearer cyborgs aim true more often (the rest go wide) and hit harder. A cyborg flashes yellow when it fires, and the border flashes red when you're hit.
- **Fog and muzzle-flash lighting.** Walls fade with distance in three bands (under 4 tiles, 4–8, beyond 8), each band a step along a colour ramp towards the dark grey of the ceiling, and the floor darkens in its two rows nearest the horizon. Firing lights everything up: the frame with the shot moves every wall two steps brighter along a ramp towards warm white (so near walls flash brightest and fogged walls only back to normal), the next frame one step, and cyborgs and pickups turn white for those frames. It is all screen-RAM colour per column, chosen by the C64 from the distance the coprocessor already returns: a column is recoloured only when its colours change, or for every column on a frame whose light differs from the one that buffer last showed. It costs about 2.5% of the frame rate.
- **Cyborg deaths.** A cyborg you destroy throws off plasma sparks where it's hit and flashes, then collapses in four frames the coprocessor draws like any other pose: it recoils, buckles at the knees, slumps sideways onto them and lies in a heap with its arm cannon still glowing. About 0.6 s after the hit, the wreck explodes and leaves the ammo drop. The C64 picks the frame from the time since the hit; frames 0–2 bend the standing figure (torso leaning over, legs folding), so the art stays one shape.
- **Particles.** A destroyed cyborg's wreck bursts into sparks and white-hot debris that bounces across the floor and cools to red and grey; a shot that misses throws up dust where it meets the wall; a bolt trails blue sparks and bursts on walls, doors and you. The coprocessor runs up to 64 particles (gravity, bounces off floor, ceiling and walls, colour by age), projects them with the bolts and leaves out what's behind walls. The C64 plots the list into the bitmap: over a wall as colour-RAM pixels (walls never use that bit pair), over ceiling and floor as screen-RAM pixels, saving every byte it changes and putting it back before the next frame is drawn in that buffer, so unchanged columns can still be skipped. Colour RAM isn't double-buffered, so its changes are made at the flip, in the interrupt.
- **Status bar** in the bottom character row: health, ammo and cyborgs left, drawn in a small 3×5 font. "Destroyed" at 0 health, "exit reached" at the exit; fire starts a new game.
- **About 11 fps** (10.7 along the demo walk) on PAL while moving (8–20 depending on how much wall is on screen), with the game itself running at a steady 50 steps a second.

The flat-shaded character-mode version, which ran at 50 fps, is tagged `charmode-v2`.

Wolf3D's source code (id Software, 1995) was used **as a reference** for the mechanics: door timings and blocking (`WL_ACT1.C`), stand/chase states and trying another direction when blocked (`WL_ACT2.C`, `WL_STATE.C`), and enemy fire whose hit chance and damage fall with distance (`T_Shoot` in `WL_ACT2.C`). None of its code, art, levels or other data is included. The implementation here is new 6502 and C.

## Who does what

| C64 (6510) | Coprocessor |
|---|---|
| Owns the map, doors and enemies | Keeps a copy of the map |
| Joystick, player movement, collision | — |
| Door timers; enemy behaviour, movement and collision | — |
| Each frame: sends player position, door openings and enemy positions; starts the work | Casts 120 rays with sliding doors (one per column for the distance, two more for the texture coordinate); transforms the enemies into screen space; checks line of sight to each and the direction to the player; draws each visible cyborg's sprite image at its exact size, clipped against the walls; moves the particles and projects them and the bolts into a list of plots |
| Turns distances into wall sizes, picks textures and colours, draws every texel; picks each cyborg's pose and colour, sorts them, copies their images into sprite memory and places the sprites; moves the plasma bolts and asks for bursts; plots every particle | — |

### Timing (VICE, PAL, demo walk)

| | C64 cycles |
|---|---|
| One PAL frame | 19,656 |
| Game steps caught up per frame (input, doors, AI; one step per 50 Hz tick) | 800–11,500 |
| Send and cast | about 1,800 |
| Drawing a frame while moving | 56,000–100,000, depending on wall height |
| Drawing a frame standing still (every column unchanged) | 2,800 |
| Copying the cyborg images | about 1,800 per cyborg on screen |
| Music and effects (in the interrupt) | about 150–300 per tick |
| Plotting particles | about 150 each (debris from one cyborg: 30 plots) |
| Average frame along the demo walk | 90,000 (4.6 PAL frames, **10.9 fps**) |

Drawing is all C64 work, and it dominates. The coprocessor can't speed it up without drawing for the C64 (see "Where the time goes").

The emulated coprocessor reports busy for 400 cycles per command (`-coprocycles`). That's a guess at RP2350 speed, not a measurement.

## How the screen works

The view is a **multicolour bitmap**: 40 columns of one byte (4 pixels) by 200 rows. The 3D view uses the top 192 rows as 96 *row pairs*. Each texel row is written to two pixel rows, so a texel is 2 pixels wide (one multicolour pixel, 4 hi-res pixels) and at least 2 high. Character row 24 is left black for a status bar.

**Colours.** Each 4×8 cell can show four colours:

| Bit pair | Colour source | Used for |
|---|---|---|
| 00 | $D021, black | mortar, seams |
| 01 | screen RAM, high nibble | the texture's main colour |
| 10 | screen RAM, low nibble | its shade |
| 11 | colour RAM | ceiling (rows 0–11) or floor (rows 12–23) |

The horizon is on a character boundary, so colour RAM is set once at start-up and never written again. Screen RAM is written only when the tile type in a column changes. Ceiling and floor are bytes of $FF.

**Double buffering.** Two complete displays, in VIC banks 1 ($4000) and 2 ($8000), each with its own screen RAM, bitmap and sprite slots. The C64 copies the cyborg images into the slots of the display it is drawing. A raster interrupt where the status bar starts counts 50 Hz ticks. When a frame is ready, the same interrupt swaps the bank and applies the sprite shadow registers, so walls and sprites always change together.

**Textures.** A texture is 32×32 texels at 2 bits each, stored as 64 pre-packed columns of 32 bytes. Column `u | d<<5` holds texel *u* in the byte's left half and texel *u+d* in its right half. The coprocessor gives each screen column *u* and *d* from two extra rays at the column's quarter points, so near walls show both texels and far walls show neighbouring ones. Three textures, in original art: stone, hull plates and a door. The map tile picks the texture and its colour pair.

**Drawing a column.** Walls are symmetric about the horizon, so the C64 draws row pairs 47−i and 48+i together with unrolled code:

```
ldy h2              ; half wall height in row pairs, 0-127
lda rowt_r,y        ; texel row for this row pair at this height
tay
lda (tcol),y        ; texel byte, top half
sta bitmap+row,x
sta bitmap+row+1,x
lda (tcolf),y       ; same index in a vertically flipped copy: bottom half
sta bitmap+row',x
sta bitmap+row'+1,x
```

That's 39 cycles for 4 pixel rows. There are four copies: two buffers × two screen halves, because X (column × 8) can only reach half the width. Each call runs from the horizon outwards and stops at an `RTS` patched in at the wall's edge. Rows that were wall in this buffer last time but aren't now are cleared with the same code and an all-$FF column. A column whose distance, tile and texture coordinate are the same as in this buffer's last frame is skipped.

The C64 looks up `h2` from the distance in two 256-byte tables. `rowt_r` is a 128-byte table per row pair (6 KB in all).

**Game timing.** The game runs once per 50 Hz tick, catching up before each frame (at most 6 steps), so movement, doors and enemies keep real-time speed at any frame rate. The next cast overlaps the wait for the last frame to be shown.

### Where the time goes

Drawing a full-height column costs about 48 × 39 = 1,900 cycles in the unrolled code, which is 75,000 for a screen of walls. Per-column setup, clearing, the VIC's bad lines and the interrupt bring the measured worst case to about 100,000. The ways to go faster all change the look or move work off the C64:

- **Texels 4 rows high** instead of 2: about 30% less drawing, chunkier walls.
- **A narrower view**, for example 32 columns with a HUD at the side: 20% less.
- **The coprocessor writes the bitmap** through DMA or a RAM expansion. That's how RAD Doom and the SuperCPU go fast, but it would take drawing away from the C64, which this project avoids.

## Register map (protocol version 7)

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
| $0E | R | Protocol version (7) |
| $0F | W | Command: $01 = cast and transform |
| $0F | R | Status: bit 7 set while busy |
| $10–$1F | W | How far doors 0–15 are open: 0 closed … 255 fully open |
| $20–$3F | W | Objects 0–7: X lo, X hi, Y lo, Y hi (8.8 tiles) |
| $40–$4F | R | Object screen X, low then high bytes (signed pixels; 0–319 is on screen) |
| $50–$5F | R | Object depth, low then high bytes (8.8 tiles along the view) |
| $60–$67 | R | Object flags: bit 7 = in front of the camera; bit 6 = clear line of sight from the player |
| $128–$12F | W | ($DF28–$DF2F) Objects 0–7: shape. 0 = cyborg standing, 1 = left leg up, 2 = right leg up, 3 = medkit, 4 = ammo crate, 5–8 = cyborg dying (recoil, buckle, slump, wreck) |
| $130 | W | ($DF30) Choose the object whose image $DF31 reads, and start from its first byte |
| $131 | R | ($DF31) The chosen object's image, one byte per read: 63 bytes for the top sprite, then 63 for the bottom one, in VIC-II multicolour sprite format |
| $140–$147 | R | ($DF40–$DF47) Objects 0–7: VIC-II Y of the top sprite |
| $148–$14F | R | ($DF48–$DF4F) VIC-II Y of the bottom sprite |
| $150–$157 | R | ($DF50–$DF57) VIC-II X, low 8 bits (both sprites) |
| $158–$15F | R | ($DF58–$DF5F) VIC-II X, bit 8 |
| $160–$167 | R | ($DF60–$DF67) Image flags: bit 7 = an image to show (on screen, in range, not wholly behind walls); bit 0 = expand both sprites 2× |
| $170–$17F | R | ($DF70–$DF7F) Objects 0–7: direction to the player, X then Y, signed (127 = 1) |
| $180 | W | ($DF80) Game ticks since the last cast: how far the particles move |
| $181–$185 | W | ($DF81–$DF85) Burst position: X lo, X hi, Y lo, Y hi (8.8), height (0 floor – 255 ceiling) |
| $186 | W | ($DF86) Start a burst there: 1 explosion, 2 dust, 3 plasma |
| $187 | W | ($DF87) Start a burst where the last cast's centre ray met a wall |
| $188 | W | ($DF88) Number of plasma bolts (0–4) |
| $190–$19F | W | ($DF90–$DF9F) Bolts 0–3: X lo, X hi, Y lo, Y hi |
| $1A0 | R/W | ($DFA0) Read: plots from the last cast (up to 80). Write: read $DFA1 from the start |
| $1A1 | R | ($DFA1) The plots, one byte per read, 3 a plot: column (0–39), row pair (0–95), pixel (0–3) + colour × 4 |
| $80–$CF | R | Per column: wall distance, low then high bytes (8.8 tiles) |
| $D0–$F7 | R | Per column: map tile hit (bits 0–6); bit 7 set for a Y-facing side |
| $100–$127 | R | ($DF00–$DF27, I/O2) Per column: texture coordinate. Bits 0–4: texel column *u* under the left half; bit 5: the right half shows *u*+1. *u* grows left to right as you look at a face, and a door's texture moves with the door |

**Map tiles:**
- 0: empty
- $01–$3F: wall ($05 is the exit switch: a wall to the coprocessor, the exit to the C64)
- $40–$4F: doors 0–15 that you walk through east–west
- $50–$5F: doors 0–15 that you walk through north–south

A door sits in the middle of its tile and slides sideways as it opens.

## Layout

| Path | What it is |
|---|---|
| `core/` | The coprocessor's logic, portable C. The same file goes into VICE now and the RP2350 firmware later |
| `tests/test_core.c` | Host tests for the core: doors, texture coordinates, object transform, line of sight (`make test`) |
| `vice/` | VICE cartridge model (`copro_cart.c`) and `apply.sh`, which adds it to a VICE 3.10 source tree |
| `c64/raycast.asm` | The game (64tass) |
| `c64/sound.asm` | SID music and effects driver |
| `c64/particles.asm` | Plasma bolts, particle plotting and restoring |
| `c64/gen_tables.py` | Builds the lookup tables and textures |
| `docs/hardware/` | The prototype cartridge: schematic, wiring list, bill of parts, and a KiCad PCB with Gerbers |
| `docs/modes.md` | How the firmware will host several modes (the raycaster is one) and how a C64 program picks or uploads one |
| `tools/gen_schematic.py` | Builds the schematic and wiring list from its netlist |
| `tools/gen_kicad.py`, `tools/kicad_board.py` | Build the KiCad schematic and PCB from the same netlist (`make kicad`, `make route`, `make fab`) |
| `tools/vice_probe.py` | Runs the demo build in headless VICE through the remote monitor, times each frame and takes screenshots |

Character row 24 of both bitmaps is the status bar. It's redrawn into both only when a value changes.

**Memory** (KERNAL and BASIC are switched out; the program loads as one 50 KB file from $0801 to $CFFF):

| Address | Contents |
|---|---|
| $0801–$27FF | Code and small tables (about 6.8 KB used) |
| $2800 | Wall textures (6 KB) |
| $4000 / $4400 / $4640 / $5800 / $6000 | Bank 1: screen A, 7 sprite slots (one blank, two per cyborg), column code, gun frames, bitmap A |
| $7F40 | Texel rows for row pair 47 |
| $8000 / $8400 / $8800 / $9000 / $A000 | Bank 2: screen B, 7 sprite slots, gun frames (copied at start-up), sound driver, music and particle code and lists (the VIC sees the character ROM at $9000–$9FFF, so only the CPU uses that RAM), bitmap B |
| $C000 | Texel rows for row pairs 0–31 |
| $E000 / $F800 | Flipped textures, texel rows 32–46. These load at $A000 and are copied up at start-up |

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

Without `-copro`, or with an older cartridge, the program prints "no coprocessor (protocol 7) at $de00".

### Demo build and measurements

```sh
64tass -C -a -B -I c64 -D DEMO=1 -L c64/raycast-demo.lst -o c64/raycast-demo.prg c64/raycast.asm
tools/vice_probe.py /path/to/x64sc c64/raycast-demo.prg c64/raycast-demo.lst /tmp/shots
```

`DEMO=1` replays a scripted walk instead of reading the joystick. It goes through a door into the next room and shoots the cyborgs that come after you.

## Known limits

- **Sprites:** a cyborg stops growing at 84 pixels, which it reaches about 2 tiles away, and at most three are drawn at once (the VIC-II has eight sprites, and the gun uses two). Above 42 pixels tall the image has half the resolution, because it uses the VIC-II's 2× expansion. Clipping against walls is to the nearest multicolour sprite pixel (2 screen pixels, 4 when expanded), and cyborgs don't hide each other.
- **One level.** The exit ends the game; there's no next level or score yet.
- **Sound:** effects share one voice, so a new one can cut off the last. No filter yet.
- **Very close walls:** the texel-row tables stop at a half height of 127 row pairs (about 0.47 tiles away). Nearer than that, the texture is slightly squashed vertically.
- **Load size:** 50 KB, which loads slowly from a real 1541 without a fast loader or a packer.
- **Map size:** maps are 16×16.

## Next steps

- **Your theme:** walls, doors, enemy art, colours and name.
- **Music:** more patterns, a title tune, and a music on/off key.
- **Gameplay:** more levels, a score and level stats at the exit, more enemy types.
- **Bigger maps and levels:** 64×64 maps with an object layer.
- **More from the engine:** more textures, door frames on the walls beside doors, push-walls, a sprite multiplexer for more cyborgs at once.
- **More effects:** screen shake, exploding barrels.
- **Real hardware:** the prototype cartridge (a Pico 2 and 74LVC245 buffers) is designed in [`docs/hardware/`](docs/hardware/README.md), with a schematic, bill of parts and a routed through-hole PCB ready to order. Next are building it and the RP2350 firmware, with the raycaster as the first of several [modes](docs/modes.md).
