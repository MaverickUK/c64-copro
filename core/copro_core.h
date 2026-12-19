/*
 * copro_core.h - the coprocessor's logic, independent of where it runs.
 *
 * The same file is built into the VICE cartridge model and (later) the
 * RP2350 firmware. It knows nothing about bus timing: the host calls
 * copro_write() / copro_read() with the low 8 bits of an I/O1 address
 * ($DE00-$DEFF) and copro_command() when a command byte arrives.
 *
 * Register map (offsets from $DE00), protocol version 1:
 *
 *   $00-$01  W   player X, 8.8 fixed point, in map tiles (lo, hi)
 *   $02-$03  W   player Y, 8.8 fixed point
 *   $04      W   view angle, 0-255 = full circle; 0 = +X, 64 = +Y
 *   $08      RW  map address (0-255; 16x16 map, index = y*16 + x)
 *   $09      RW  map data; write stores and auto-increments the address
 *   $0D      R   signature $A5
 *   $0E      R   protocol version
 *   $0F      W   command: $01 = cast 40 rays
 *            R   status: bit 7 set while busy
 *   $80-$A7  R   per column: perpendicular distance, low byte (8.8 tiles)
 *   $A8-$CF  R   per column: perpendicular distance, high byte
 *   $D0-$F7  R   per column: bits 0-6 tile id, bit 7 = hit a Y-facing side
 */
#ifndef COPRO_CORE_H
#define COPRO_CORE_H

#include <stdint.h>

#define COPRO_SIGNATURE   0xA5
#define COPRO_VERSION     0x01
#define COPRO_COLUMNS     40
#define COPRO_MAP_W       16
#define COPRO_MAP_H       16

#define COPRO_REG_POSX    0x00
#define COPRO_REG_POSY    0x02
#define COPRO_REG_ANGLE   0x04
#define COPRO_REG_MAPADDR 0x08
#define COPRO_REG_MAPDATA 0x09
#define COPRO_REG_SIG     0x0D
#define COPRO_REG_VERSION 0x0E
#define COPRO_REG_CMD     0x0F
#define COPRO_RES_DISTLO  0x80
#define COPRO_RES_DISTHI  0xA8
#define COPRO_RES_TILE    0xD0

#define COPRO_CMD_CAST    0x01

typedef struct copro_s {
    uint8_t regs[256];      /* what the C64 sees at $DE00-$DEFF */
    uint8_t map[COPRO_MAP_W * COPRO_MAP_H];
    uint8_t map_addr;
} copro_t;

void    copro_reset(copro_t *c);
/* Returns the command byte if the write started a command, else 0.
   The host then calls copro_run() (at once in VICE; on core 1 on the RP2350). */
uint8_t copro_write(copro_t *c, uint8_t reg, uint8_t value);
uint8_t copro_read(copro_t *c, uint8_t reg, int busy);
void    copro_run(copro_t *c, uint8_t cmd);

#endif
