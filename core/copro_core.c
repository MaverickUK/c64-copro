/*
 * copro_core.c - coprocessor logic: register file, map store, ray caster.
 *
 * Only the heavy maths lives here. The C64 owns the game: it keeps the map
 * and player state, does movement and collision, turns distances into wall
 * heights and draws the screen.
 */
#include <math.h>
#include <string.h>

#include "copro_core.h"

#define FOV_PLANE 0.66f   /* camera plane half-width: about 66 degrees */

void copro_reset(copro_t *c)
{
    memset(c, 0, sizeof(*c));
}

uint8_t copro_write(copro_t *c, uint8_t reg, uint8_t value)
{
    switch (reg) {
        case COPRO_REG_MAPADDR:
            c->map_addr = value;
            return 0;
        case COPRO_REG_MAPDATA:
            c->map[c->map_addr++] = value;
            return 0;
        case COPRO_REG_CMD:
            return value;
        default:
            if (reg < 0x08) {
                c->regs[reg] = value;
            }
            return 0;
    }
}

uint8_t copro_read(copro_t *c, uint8_t reg, int busy)
{
    switch (reg) {
        case COPRO_REG_MAPADDR: return c->map_addr;
        case COPRO_REG_MAPDATA: return c->map[c->map_addr];
        case COPRO_REG_SIG:     return COPRO_SIGNATURE;
        case COPRO_REG_VERSION: return COPRO_VERSION;
        case COPRO_REG_CMD:     return busy ? 0x80 : 0x00;
        default:                return c->regs[reg];
    }
}

static int map_at(const copro_t *c, int x, int y)
{
    if (x < 0 || y < 0 || x >= COPRO_MAP_W || y >= COPRO_MAP_H) {
        return 1;   /* outside the map counts as wall */
    }
    return c->map[y * COPRO_MAP_W + x];
}

/* Classic grid DDA, one ray per screen column. */
static void cast(copro_t *c)
{
    const float px = (c->regs[0] | (c->regs[1] << 8)) / 256.0f;
    const float py = (c->regs[2] | (c->regs[3] << 8)) / 256.0f;
    const float a = c->regs[COPRO_REG_ANGLE] * (2.0f * 3.14159265f / 256.0f);
    const float dirx = cosf(a), diry = sinf(a);
    /* Y grows downwards on the map, so the camera plane is the direction
       turned clockwise: screen right is (-sin, cos). */
    const float planex = -diry * FOV_PLANE, planey = dirx * FOV_PLANE;

    for (int col = 0; col < COPRO_COLUMNS; col++) {
        const float camx = 2.0f * (col + 0.5f) / COPRO_COLUMNS - 1.0f;
        const float rx = dirx + planex * camx, ry = diry + planey * camx;
        int mx = (int)px, my = (int)py;
        const float ddx = rx == 0.0f ? 1e30f : fabsf(1.0f / rx);
        const float ddy = ry == 0.0f ? 1e30f : fabsf(1.0f / ry);
        int stepx, stepy, side = 0, tile = 0;
        float sdx, sdy, dist;

        if (rx < 0) { stepx = -1; sdx = (px - mx) * ddx; }
        else        { stepx =  1; sdx = (mx + 1.0f - px) * ddx; }
        if (ry < 0) { stepy = -1; sdy = (py - my) * ddy; }
        else        { stepy =  1; sdy = (my + 1.0f - py) * ddy; }

        for (int steps = 0; steps < 64; steps++) {
            if (sdx < sdy) { sdx += ddx; mx += stepx; side = 0; }
            else           { sdy += ddy; my += stepy; side = 1; }
            tile = map_at(c, mx, my);
            if (tile) {
                break;
            }
        }
        dist = side == 0 ? sdx - ddx : sdy - ddy;

        int d = (int)(dist * 256.0f + 0.5f);
        if (d < 1) d = 1;
        if (d > 0xFFFF) d = 0xFFFF;
        c->regs[COPRO_RES_DISTLO + col] = (uint8_t)d;
        c->regs[COPRO_RES_DISTHI + col] = (uint8_t)(d >> 8);
        c->regs[COPRO_RES_TILE + col] = (uint8_t)((tile & 0x7F) | (side << 7));
    }
}

void copro_run(copro_t *c, uint8_t cmd)
{
    if (cmd == COPRO_CMD_CAST) {
        cast(c);
    }
}
