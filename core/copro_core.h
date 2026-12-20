/*
 * copro_core.h - the coprocessor's logic, independent of where it runs.
 *
 * The same file is built into the VICE cartridge model and (later) the
 * RP2350 firmware. It knows nothing about bus timing: the host calls
 * copro_write() / copro_read() with a 9-bit register number, 0-255 for
 * I/O1 ($DE00-$DEFF) and 256-511 for I/O2 ($DF00-$DFFF), and copro_run()
 * when a command byte arrives.
 *
 * Register map (offsets from $DE00), protocol version 4:
 *
 *   $00-$01  W   player X, 8.8 fixed point, in map tiles (lo, hi)
 *   $02-$03  W   player Y, 8.8 fixed point
 *   $04      W   view angle, 0-255 = full circle; 0 = +X, 64 = +Y
 *   $06      W   number of objects in $20-$3F (0-8)
 *   $08      RW  map address (0-255; 16x16 map, index = y*16 + x)
 *   $09      RW  map data; write stores and auto-increments the address
 *   $0D      R   signature $A5
 *   $0E      R   protocol version
 *   $0F      W   command: $01 = cast 40 rays and transform the objects
 *            R   status: bit 7 set while busy
 *   $10-$1F  W   door 0-15 opening: 0 closed ... 255 fully open
 *   $20-$3F  W   objects 0-7: X lo, X hi, Y lo, Y hi (8.8 tiles)
 *
 *   $40-$47  R   object screen X, low byte (pixels, 0-319 on screen)
 *   $48-$4F  R   object screen X, high byte (signed: off-screen is fine)
 *   $50-$57  R   object depth, low byte (8.8 tiles along the view)
 *   $58-$5F  R   object depth, high byte
 *   $60-$67  R   object flags: bit 7 in front of the camera,
 *                              bit 6 clear line of sight from the player
 *   $80-$A7  R   per column: perpendicular wall distance, low byte (8.8)
 *   $A8-$CF  R   per column: distance, high byte
 *   $D0-$F7  R   per column: bits 0-6 map tile hit, bit 7 Y-facing side
 *
 *   $100-$127 R  ($DF00-$DF27) per column: texture coordinate.
 *                bits 0-4: u, the texel column (0-31) under the column's
 *                left half; bit 5: the right half shows texel u+1 (else u).
 *                u grows from left to right as you look at a face.
 *   $128-$12F W  ($DF28) object 0-7 pose: 0 standing, 1 left leg up,
 *                2 right leg up
 *   $130      W  ($DF30) select object 0-7's sprite image; restarts $DF31
 *   $131      R  ($DF31) image data, 126 bytes in a row: the top sprite's
 *                63 bytes, then the bottom sprite's 63 (multicolour:
 *                01 = $D025, 10 = sprite colour, 11 = $D026)
 *   $140-$147 R  ($DF40) object: VIC Y of the top sprite
 *   $148-$14F R  ($DF48) object: VIC Y of the bottom sprite
 *   $150-$157 R  ($DF50) object: VIC X of both sprites, low byte
 *   $158-$15F R  ($DF58) object: VIC X, bit 8
 *   $160-$167 R  ($DF60) object: bit 7 an image to show (in front, big
 *                enough, not all behind walls); bit 0 X/Y expansion on
 *
 * The coprocessor draws each enemy as two stacked multicolour sprites at
 * its exact size, standing on the floor, and clears every pixel column
 * that is behind the wall the C64 draws in that screen column.
 *
 * Map tiles: 0 empty, $01-$3F wall, $40-$4F door 0-15 with its face on
 * the tile's X middle (you pass through it east-west), $50-$5F door 0-15
 * with its face on the Y middle (pass north-south). An opening door
 * slides sideways: a ray passes the part of the tile that is open.
 */
#ifndef COPRO_CORE_H
#define COPRO_CORE_H

#include <stdint.h>

#define COPRO_SIGNATURE   0xA5
#define COPRO_VERSION     0x07
#define COPRO_COLUMNS     40
#define COPRO_MAP_W       16
#define COPRO_MAP_H       16
#define COPRO_OBJECTS     8
#define COPRO_DOORS       16

#define COPRO_REG_POSX    0x00
#define COPRO_REG_POSY    0x02
#define COPRO_REG_ANGLE   0x04
#define COPRO_REG_NOBJ    0x06
#define COPRO_REG_MAPADDR 0x08
#define COPRO_REG_MAPDATA 0x09
#define COPRO_REG_SIG     0x0D
#define COPRO_REG_VERSION 0x0E
#define COPRO_REG_CMD     0x0F
#define COPRO_REG_DOORS   0x10
#define COPRO_REG_OBJS    0x20
#define COPRO_RES_OBJXLO  0x40
#define COPRO_RES_OBJXHI  0x48
#define COPRO_RES_OBJDLO  0x50
#define COPRO_RES_OBJDHI  0x58
#define COPRO_RES_OBJFLG  0x60
#define COPRO_RES_DISTLO  0x80
#define COPRO_RES_DISTHI  0xA8
#define COPRO_RES_TILE    0xD0
#define COPRO_RES_TEXCOL  0x100  /* I/O2 */
#define COPRO_REG_POSE    0x128   /* $DF28-$DF2F W shape: 0 cyborg standing, 1 left leg up,
                                     2 right leg up, 3 medkit, 4 ammo crate,
                                     5-8 cyborg dying (recoil, buckle, slump, wreck) */
#define COPRO_REG_IMGSEL  0x130
#define COPRO_RES_IMGDATA 0x131
#define COPRO_RES_SPRTY   0x140
#define COPRO_RES_SPRBY   0x148
#define COPRO_RES_SPRXLO  0x150
#define COPRO_RES_SPRXHI  0x158
#define COPRO_RES_SPRFLG  0x160
#define COPRO_IMG_BYTES   126

/* Particles (protocol 6). The coprocessor moves them; the C64 plots them. */
#define COPRO_RES_AIMX    0x170   /* $DF70-$DF77 R object -> player direction X, signed, 127 = 1 */
#define COPRO_RES_AIMY    0x178   /* $DF78-$DF7F R direction Y */
#define COPRO_REG_DT      0x180   /* $DF80 W game ticks since the last cast (particle time) */
#define COPRO_REG_EMITX   0x181   /* $DF81-$DF84 W emit at X lo, X hi, Y lo, Y hi (8.8) */
#define COPRO_REG_EMITZ   0x185   /* $DF85 W height: 0 floor .. 255 ceiling */
#define COPRO_REG_EMIT    0x186   /* $DF86 W emit a burst of this type at EMITX/Y/Z */
#define COPRO_REG_EMITHIT 0x187   /* $DF87 W emit this type where the centre ray hit the wall */
#define COPRO_REG_NBOLT   0x188   /* $DF88 W number of plasma bolts (0-4) */
#define COPRO_REG_BOLTS   0x190   /* $DF90-$DF9F W bolts: X lo, X hi, Y lo, Y hi */
#define COPRO_RES_PCOUNT  0x1A0   /* $DFA0 R plots after the cast; W restarts $DFA1 */
#define COPRO_RES_PDATA   0x1A1   /* $DFA1 R 3 bytes a plot: column 0-39, row pair 0-95,
                                     pixel 0-3 | colour << 2 */
#define COPRO_PART_MAX    64
#define COPRO_PLOT_MAX    80

#define COPRO_FX_EXPLODE  1      /* a cyborg destroyed: debris and sparks */
#define COPRO_FX_PUFF     2      /* a shot hits a wall: dust */
#define COPRO_FX_PLASMA   3      /* a bolt bursts: blue sparks */

#define COPRO_CMD_CAST    0x01

#define COPRO_TILE_DOORX  0x40   /* $40-$4F */
#define COPRO_TILE_DOORY  0x50   /* $50-$5F */

typedef struct copro_s {
    uint8_t regs[512];      /* what the C64 sees at $DE00-$DFFF */
    uint8_t map[COPRO_MAP_W * COPRO_MAP_H];
    uint8_t map_addr;
    uint8_t img[COPRO_OBJECTS][COPRO_IMG_BYTES];   /* sprite images */
    uint8_t img_sel, img_pos;
    struct {
        float x, y, z, vx, vy, vz;
        uint8_t type, age, life;
    } part[COPRO_PART_MAX];
    uint8_t plot[COPRO_PLOT_MAX * 3];
    uint8_t nplot, plot_pos;
    float hitx, hity;        /* where the centre ray met a wall */
    uint32_t rng;
} copro_t;

void    copro_reset(copro_t *c);
/* Returns the command byte if the write started a command, else 0.
   The host then calls copro_run() (at once in VICE; on core 1 on the RP2350). */
uint8_t copro_write(copro_t *c, uint16_t reg, uint8_t value);
uint8_t copro_read(copro_t *c, uint16_t reg, int busy);
/* As copro_read, without the side effect of reading the image port. */
uint8_t copro_peek(copro_t *c, uint16_t reg, int busy);
void    copro_run(copro_t *c, uint8_t cmd);

#endif
