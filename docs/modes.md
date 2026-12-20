# Coprocessor modes

The cartridge hardware is a general bus device: it gives the RP2350 every access to $DE00–$DFFF and nothing more. What the registers mean is up to the firmware. To keep it from being built for one program, the firmware is a bus handler plus a set of **modes**. Each mode gives the registers their meaning. The raycaster is mode 1.

A C64 program finds the cartridge, picks the mode it needs and uses that mode's registers. A program can also upload a mode of its own, as RP2350 code, so a new project doesn't need new firmware.

**Status:** a design. Neither the firmware nor the VICE model has this yet. Until they do, the cartridge is the raycaster alone.

## Address space

| Range | Belongs to |
|---|---|
| $DE00–$DFEF | The active mode: 496 registers, laid out however it likes |
| $DFF0–$DFFF | The management area, the same in every mode |

A mode never uses $DFF0–$DFFF, so a program can always reach the management area, whatever mode it finds the cartridge in.

## Management registers

| Address | R/W | Meaning |
|---|---|---|
| $DFF0–$DFF3 | R | ID: `CPRO` in ASCII ($43 $50 $52 $4F) |
| $DFF4 | R | Management protocol version: 1 |
| $DFF5 | R | Firmware version |
| $DFF6 | R | Number of modes installed |
| $DFF7 | — | Reserved, reads 0 |
| $DFF8–$DFF9 | RW | Argument: a mode ID (low, high), or the reset key |
| $DFFA | W | Command (below) |
| $DFFA | R | Status: bit 7 busy; bit 6 the last command failed; bits 0–5 error code |
| $DFFB | RW | Data port. Reads the mode list; writes upload data. Moves on one byte per access |
| $DFFC–$DFFD | R | Active mode ID (low, high) |
| $DFFE | RW | Interrupt. Bit 0 (RW): enabled. Bit 7 (R): the cartridge is pulling /IRQ low. Write with bit 7 set to acknowledge |
| $DFFF | — | Reserved, reads 0 |

Wait for bit 7 of $DFFA to clear before giving another command. `BIT $DFFA` puts busy in N and failed in V.

### Commands

| Code | Command | Argument | What it does |
|---|---|---|---|
| $01 | Select mode | Mode ID | Switches to the mode and puts its registers in their power-up state. Error $01 if it isn't installed |
| $02 | List modes | — | Restarts the data port at the mode list: one 20-byte record per mode, $DFF6 of them |
| $03 | Begin upload | — | Empties the upload buffer and restarts the data port. Every write to $DFFB adds a byte |
| $04 | Install upload | — | Checks the uploaded image and installs it as a mode, in RAM until power-off. Errors $02, $03, $05 |
| $05 | Store mode | Mode ID | Copies an installed uploaded mode to flash, so it is there after power-off. Error $04 |
| $06 | Delete stored mode | Mode ID | Removes a mode stored with $05. Built-in modes can't be deleted |
| $07 | Set power-up mode | Mode ID | The mode the cartridge starts in, kept in flash. Out of the box: mode 1 |
| $E0 | Reset the C64 | Key $52 $53 (`RS`) | Pulls /RESET low for 20 ms. The key stops a stray write from resetting the machine. Error $06 without it |

| Error | Meaning |
|---|---|
| $01 | No mode with that ID |
| $02 | Bad image: wrong magic, size or CRC |
| $03 | Not enough memory |
| $04 | Flash write failed |
| $05 | A mode with that ID is already installed |
| $06 | Wrong reset key |
| $3F | Unknown command |

### Mode list record (20 bytes)

| Offset | Size | Contents |
|---|---|---|
| 0 | 2 | Mode ID (low, high) |
| 2 | 1 | Mode version |
| 3 | 1 | Flags: bit 0 built in, bit 1 uploaded, bit 2 stored in flash, bit 3 power-up mode |
| 4 | 16 | Name, ASCII, padded with zeros |

## Using it from the C64

**Finding the cartridge.** Check all four ID bytes. A missing cartridge reads as whatever was last on the bus, so one byte isn't enough.

```
detect  ldx #3
-       lda $dff0,x
        cmp cartid,x
        bne none
        dex
        bpl -
        lda $dff4           ; management protocol version
        beq none
        ...                 ; found
cartid  .text "CPRO"
```

**Selecting a mode.** Always select your mode, even one you expect to be active, so you don't depend on the power-up setting:

```
        lda #<1             ; mode 1: raycaster
        sta $dff8
        lda #>1
        sta $dff9
        lda #$01            ; select mode
        sta $dffa
-       bit $dffa
        bmi -               ; busy
        bvs error           ; failed: no such mode
```

Then check the mode's own version in its registers. The raycaster has it at $DE0E.

**Interrupts.** A mode raises an interrupt when it has something to report, for example when a command it was running finishes. A mode documents what raises one. Interrupts are off at power-up and after every C64 reset. Turn them on with `LDA #1 : STA $DFFE`. In the IRQ handler:

```
        bit $dffe
        bpl notcart         ; not us: CIA or VIC
        lda #$81            ; acknowledge, keep enabled
        sta $dffe
        ...
```

## After a reset

When the C64 resets, the cartridge goes back to the power-up mode, turns interrupts off and lets go of /IRQ. A crashed or finished program therefore can't leave the next one a mode it didn't ask for. Uploaded modes stay installed until power-off.

The current game doesn't know about modes. It works unchanged as long as the power-up mode is the raycaster (mode 1).

## Uploading a mode

A mode is RP2350 machine code. The C64 sends it as an image through the data port:

```
        lda #$03            ; begin upload
        sta $dffa
        ...                 ; write every byte of the image to $dffb
        lda #$04            ; install upload
        sta $dffa
-       bit $dffa
        bmi -
        bvs error
```

Then select it by its ID like any other mode. A loop of `LDA (ptr),Y : STA $DFFB` sends about 70 KB a second, so a 32 KB mode takes under half a second once it's loaded from disk.

### Image format

| Offset | Size | Contents |
|---|---|---|
| 0 | 4 | Magic `CPMD` |
| 4 | 1 | Image format version: 1 |
| 5 | 1 | Reserved, 0 |
| 6 | 2 | Mode ID |
| 8 | 1 | Mode version |
| 9 | 1 | Reserved, 0 |
| 10 | 16 | Name, ASCII, padded with zeros |
| 26 | 6 | Reserved, 0 |
| 32 | 4 | Code size in bytes |
| 36 | 4 | CRC-32 of the code |
| 40 | 4 | Offset of the mode table (below) in the code |
| 44 | 20 | Reserved, 0 |
| 64 | | Code: position-independent ARM Thumb, at most 128 KB |

All numbers are little-endian. The code is built against a header from the firmware, `copro_mode.h`, which will also fix the calling convention and the helpers the firmware offers (memory, timing). That header comes with the firmware.

## Mode IDs

| ID | Mode |
|---|---|
| $0000 | Reserved: no mode |
| $0001 | Raycaster, `core/` in this repository (register map in the main README) |
| $0002–$7FFF | Built-in modes, assigned in this table |
| $8000–$FFFF | Your own and uploaded modes. Pick one at random to avoid clashes |

## Inside the firmware

Each mode, built-in or uploaded, provides a table the bus handler calls:

```c
struct copro_mode {
    uint16_t id;
    uint8_t  version;
    char     name[16];
    size_t   state_size;                    /* the firmware allocates it */
    void    (*reset)(void *state, uint8_t *image);
    void    (*write)(void *state, uint8_t *image, uint16_t reg, uint8_t value);
    uint8_t (*read)(void *state, uint16_t reg);       /* live registers only */
    void    (*work)(void *state, uint8_t *image);     /* runs on core 0 */
    uint8_t  live[62];                      /* bitmap: which registers call read() */
};
```

- **Reads have to be fast.** The C64 wants the byte about 350 ns after PHI2 rises. So the bus handler (core 1) answers most reads from `image`, a 496-byte copy of the mode's registers, which the mode keeps up to date. Only registers marked in `live` call `read()`, such as ports that move on one byte per read. Those calls must return in well under 100 ns and run from RAM.
- **Writes** call `write()` on core 1, in order. It stores the value and returns. If the write starts work, it sets the busy bit in `image` before returning, so the C64's very next read sees it, and asks for `work()`.
- **Work** runs on core 0. When it finishes it updates `image`, clears busy and may raise an interrupt.
- **The raycaster** fits this as it is. `copro_write()`, `copro_read()` and `copro_run()` in `core/` become `write`, `read` and `work`; the sprite-image port ($DF31) and the particle-plot port ($DFA1) are its live registers.

## Rules for compatibility

- Programs check the ID and the management protocol version, select their mode by ID and check the mode's version.
- A new management version only adds commands, flags or registers in reserved places. Version 1 programs keep working.
- A mode's register map belongs to the mode. Changing its meaning means a new mode version, and the mode's own version register says which one is running.
