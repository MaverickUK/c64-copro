# Cartridge hardware: Pico 2 prototype

A first build of the coprocessor from off-the-shelf parts: a Raspberry Pi Pico 2, three 74LVC245 buffers and a NAND gate on a C64 cartridge prototype board. It answers at $DE00–$DEFF (I/O1) and $DF00–$DFFF (I/O2), the same 9-bit register space as the VICE model, so the game runs unchanged.

![Schematic](schematic.svg)

| File | What it is |
|---|---|
| [schematic.svg](schematic.svg) | The schematic. Pins with the same net label are joined |
| [netlist.md](netlist.md) | Every net and the pins on it, to wire from |
| [bom.csv](bom.csv) | Bill of parts |
| [`tools/gen_schematic.py`](../../tools/gen_schematic.py) | The netlist itself. Builds both files above and checks that no net is left with one pin (`make schematic`) |

**Status:** a design, not built or tested yet. Check part numbers against your supplier's stock before ordering.

## How it works

```
 C64 expansion port (5 V)              3.3 V side                 Pico 2
 ------------------------              ----------                 ------
 A0-A7  ─────────────► U1 74LVC245 ─► A0-A7  ───────────────────► GP8-GP15
 PHI2, R/W, /IO1, /IO2,                PHI2, R/W, /IO1, /IO2,
 /RESET ─────────────► U2 74LVC245 ─► /RESET ──────────────────► GP16-GP20
                                         │
                                         ├─► U4 74AHC00 ─► /DOE ──┐
                                         └─ R/W ──────────► DIR ──┤
 D0-D7  ◄────────────► U3 74LVC245 ◄─► BD0-BD7 ─ R1-R8 33R ─────► GP0-GP7
 /IRQ   ◄── Q1 2N3904 (open collector) ◄── R10 ────────────────── GP21
 /RESET ◄── Q2 2N3904 (open collector) ◄── R12 ────────────────── GP22
 +5V ──── D1 1N5817 ──────────────────────────────────────────────► VSYS
                                         +3V3 ◄────────────────── 3V3(OUT)
```

- **Levels.** All three buffers run at 3.3 V from the Pico's regulator. 74LVC inputs tolerate 5 V, so they take the C64's 5 V signals safely. Their 3.3 V outputs are above the 2.0 V the C64's TTL and NMOS inputs need for a 1, so the C64 reads U3's output correctly.
- **Address and control in (U1, U2).** These two buffers have fixed direction and are always enabled, so the Pico just sees the bus. Eight address lines are enough: the core needs only A0–A7 and which of /IO1 or /IO2 is low.
- **Data (U3).** The C64's R/W sets the direction. When the C64 reads, data goes from the Pico to the C64; when it writes, from the C64 to the Pico. U3 is enabled only while PHI2 is high **and** /IO1 or /IO2 is low (`/DOE = NAND(NAND(/IO1, /IO2), PHI2)`). The hardware therefore keeps the cartridge off the bus at every other moment, whatever the firmware does. That includes while the Pico boots, crashes or is being flashed.
- **R1–R8** sit between the Pico's data pins and U3. If the firmware still has its pins as outputs when U3 turns round for a write, the resistors limit the current until it lets go.
- **/IRQ and /RESET out (Q1, Q2).** A high on GP21 or GP22 turns on a transistor that pulls the C64's line low, the same way the C64's own chips do. The cartridge can only pull these lines down, never drive them high, so it can't fight the C64's reset circuit or another interrupt source. R11 and R13 hold the transistors off until the firmware takes the pins, so the Pico booting, crashing or being flashed never interrupts or resets the C64. The /IRQ line lets a mode tell the C64 its work is done without the C64 polling the status register. The /RESET line lets the cartridge put the C64 back in a known state, for example after a firmware update. The [mode protocol](../modes.md) controls both.
- **No ROM.** /GAME and /EXROM are not connected, so the C64 boots normally and only the two I/O pages belong to the cartridge.
- **Power.** The C64's +5 V feeds VSYS through D1. A Pico 2 takes well under 100 mA, and the logic chips take a few mA more from 3V3(OUT). D1 lets the Pico stay plugged into USB for flashing and debugging while it is in the C64. R9 holds PHI2 low when the C64 is off and the Pico is on USB, so U3 stays disabled and never drives an unpowered C64.

## Pico 2 pin use

| GPIO | Signal | Direction | Notes |
|---|---|---|---|
| GP0–GP7 | D0–D7 | In/out | Through R1–R8 to U3. Contiguous for PIO `out pins, 8` |
| GP8–GP15 | A0–A7 | In | Contiguous with GP16–GP19, so one `in pins, 12` reads address and control together |
| GP16 | PHI2 | In | |
| GP17 | R/W | In | High = C64 reading |
| GP18 | /IO1 | In | Low for $DE00–$DEFF |
| GP19 | /IO2 | In | Low for $DF00–$DFFF |
| GP20 | /RESET | In | Reset the coprocessor's state when the C64 resets |
| GP21 | IRQ out | Out | High pulls the C64's /IRQ low (through Q1) |
| GP22 | RESET out | Out | High pulls the C64's /RESET low (through Q2). GP20 sees the reset too: the firmware ignores its own |
| GP26–GP28 | — | Spare | For example a debug UART |
| GP25 | LED | Out | On the Pico board |

Turn off the internal pull-downs on the bus pins. The buffers drive every input, and the RP2350's erratum E9 makes inputs with pull-downs enabled unreliable.

## Bus timing (PAL)

| | |
|---|---|
| PHI2 | 985 kHz: 1,015 ns a cycle, about 500 ns high |
| C64 reads | Data must be on the bus about 100 ns before PHI2 falls: roughly 350 ns after it rises, less the buffer delays (about 15 ns) |
| C64 writes | Data is valid about 200 ns after PHI2 rises and stays until it falls. Sample it about 300 ns in; U3 switches off a few ns after PHI2 falls, so sampling at the falling edge would be too late |

The 6510 figures are from its data sheet. Check them on a scope against your C64, and against NTSC timing if you build for an NTSC machine.

## Firmware plan

Not written yet. The firmware is a bus handler plus one or more *modes*, which give the registers their meaning. The raycaster in `core/` is the first mode. [docs/modes.md](../modes.md) describes how a C64 program finds the cartridge, lists the modes, switches between them and uploads new ones, all through a management area at $DFF0–$DFFF. The bus handler works the way `vice/copro_cart.c` does:

1. **A PIO state machine follows the bus.** It waits for PHI2 to rise and samples GP8–GP19, ignoring cycles where neither /IO1 nor /IO2 is low. It pushes the 9-bit register number and R/W to core 1.
2. **Core 1 serves the bus and nothing else.** On a read it puts the byte in the PIO's TX FIFO, and the PIO drives GP0–GP7 and sets them back to inputs when PHI2 falls. On a write the PIO samples the data late in the cycle (see above) and core 1 calls `copro_write()`.
   - Most registers are plain bytes, so core 1 can keep them in a 512-byte image and answer from it.
   - The ports that advance on each read ($DF31 sprite images, $DFA1 particle plots) go through `copro_read()`.
3. **Core 0 runs `copro_run()`** when the command byte arrives, and status bit 7 reads busy until it finishes.

The tight part is the read: about 350 ns from PHI2 rising to data on the bus. At 150 MHz that is about 50 clocks for the PIO, core 1 and the FIFOs. Running the RP2350 at 250–300 MHz gives more margin.

## Building it

1. Fit the sockets, D1, the resistors and the capacitors on the proto board, then the Pico's socket strips. Keep the decoupling capacitors next to each chip's VCC pin.
2. Wire from [netlist.md](netlist.md), one net at a time. Keep the 5 V nets (orange in the schematic, `C64_` in the list) short and away from the Pico.
3. **Power test, no chips or Pico fitted.** Plug the board into the C64, switch on, and check +5 V and GND at the sockets. Switch off.
4. Fit the Pico only. Switch on: VSYS should be about 4.7 V and 3V3 about 3.3 V. The C64 should boot to BASIC as normal.
5. Fit U1–U4. With the C64 at the BASIC prompt, /DOE (U3 pin 19) should stay high except for short pulses when the C64 touches $DE00–$DFFF.
6. Flash a test firmware that only answers $DE0D with $A5 and $DE0E with 7. `PRINT PEEK(56845)` should print 165.
7. Test the outputs. A firmware that pulses GP22 high for 10 ms should reset the C64 to the start-up screen. A firmware that holds GP21 high should freeze BASIC, because the KERNAL's interrupt handler never clears the cause; release it and BASIC carries on.

Never plug the cartridge in or out with the C64 switched on.

## Later: a custom PCB

Once the prototype works, a PCB can carry the edge connector, the buffers and either a Pico 2 as a module or a bare RP2350 with its flash and regulator. The schematic carries over as it is.
