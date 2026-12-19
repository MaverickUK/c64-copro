/*
 * copro_core.c - coprocessor logic: register file, map store, ray caster,
 * object transform and line of sight.
 *
 * Only the heavy maths lives here. The C64 owns the game: it keeps the map,
 * player, doors and enemies, runs movement, collision and AI, turns
 * distances into sizes and draws the screen.
 */
#include <math.h>
#include <string.h>

#include "copro_core.h"

#define FOV_PLANE 0.66f   /* camera plane half-width: about 66 degrees */
#define HALF_W    160.0f  /* half the screen width in pixels */

void copro_reset(copro_t *c)
{
    memset(c, 0, sizeof(*c));
}

uint8_t copro_write(copro_t *c, uint16_t reg, uint8_t value)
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
            if (reg < 0x40) {           /* inputs; results are read-only */
                c->regs[reg] = value;
            }
            return 0;
    }
}

uint8_t copro_read(copro_t *c, uint16_t reg, int busy)
{
    switch (reg) {
        case COPRO_REG_MAPADDR: return c->map_addr;
        case COPRO_REG_MAPDATA: return c->map[c->map_addr];
        case COPRO_REG_SIG:     return COPRO_SIGNATURE;
        case COPRO_REG_VERSION: return COPRO_VERSION;
        case COPRO_REG_CMD:     return busy ? 0x80 : 0x00;
        default:                return c->regs[reg & 0x1FF];
    }
}

static int map_at(const copro_t *c, int x, int y)
{
    if (x < 0 || y < 0 || x >= COPRO_MAP_W || y >= COPRO_MAP_H) {
        return 1;   /* outside the map counts as wall */
    }
    return c->map[y * COPRO_MAP_W + x];
}

static int is_door(int tile)
{
    return tile >= COPRO_TILE_DOORX && tile < COPRO_TILE_DOORY + 16;
}

static float door_open(const copro_t *c, int tile)
{
    return c->regs[COPRO_REG_DOORS + (tile & 15)] / 256.0f;
}

static float fixed88(const copro_t *c, int reg)
{
    return (c->regs[reg] | (c->regs[reg + 1] << 8)) / 256.0f;
}

static void put16(copro_t *c, int lo, int hi, int slot, int value)
{
    c->regs[lo + slot] = (uint8_t)value;
    c->regs[hi + slot] = (uint8_t)(value >> 8);
}

typedef struct hit_s {
    float dist;     /* perpendicular distance in tiles */
    int tile;       /* map tile hit */
    int side;       /* 0: X face (crossed moving along X), 1: Y face */
    float u;        /* 0..1 across the face, growing left to right on screen */
} hit_t;

/* Classic grid DDA for one ray, with sliding doors. */
static hit_t ray(const copro_t *c, float px, float py, float rx, float ry)
{
    int mx = (int)px, my = (int)py;
    const float ddx = rx == 0.0f ? 1e30f : fabsf(1.0f / rx);
    const float ddy = ry == 0.0f ? 1e30f : fabsf(1.0f / ry);
    int stepx, stepy;
    float sdx, sdy;
    hit_t h = { 64.0f, 1, 0, 0.0f };

    if (rx < 0) { stepx = -1; sdx = (px - mx) * ddx; }
    else        { stepx =  1; sdx = (mx + 1.0f - px) * ddx; }
    if (ry < 0) { stepy = -1; sdy = (py - my) * ddy; }
    else        { stepy =  1; sdy = (my + 1.0f - py) * ddy; }

    for (int steps = 0; steps < 64; steps++) {
        float tin;
        int side;
        if (sdx < sdy) { tin = sdx; sdx += ddx; mx += stepx; side = 0; }
        else           { tin = sdy; sdy += ddy; my += stepy; side = 1; }
        const int tile = map_at(c, mx, my);
        if (!tile) {
            continue;
        }
        if (!is_door(tile)) {
            h.dist = tin;
            h.tile = tile;
            h.side = side;
            /* Where along the face: Y for an X face, X for a Y face. */
            h.u = side == 0 ? py + tin * ry - my : px + tin * rx - mx;
            break;
        }
        /* Door: a plane through the middle of the tile. The ray hits it
           if it crosses the plane before leaving the tile, at a point
           the door still covers. */
        {
            const float tout = sdx < sdy ? sdx : sdy;
            const int xface = tile < COPRO_TILE_DOORY;
            const float open = door_open(c, tile);
            float tmid, along;
            if (xface) {
                if (rx == 0.0f) continue;
                tmid = (mx + 0.5f - px) / rx;
                along = py + tmid * ry - my;
            } else {
                if (ry == 0.0f) continue;
                tmid = (my + 0.5f - py) / ry;
                along = px + tmid * rx - mx;
            }
            if (tmid >= tin && tmid < tout && along >= open) {
                h.dist = tmid;
                h.tile = tile;
                h.side = xface ? 0 : 1;
                h.u = along - open;     /* the panel slides with the door */
                break;
            }
        }
    }
    /* Screen right is (-diry, dirx). Looking at an X face along +X the
       right is +Y, so u = y grows to the right; looking along -X it is
       mirrored. For a Y face, looking along +Y the right is -X. */
    if ((h.side == 0 && rx < 0) || (h.side == 1 && ry > 0)) {
        h.u = 1.0f - h.u;
    }
    if (h.u < 0.0f) h.u = 0.0f;
    if (h.u > 0.9999f) h.u = 0.9999f;
    return h;
}

/* One ray per screen column for the geometry, plus two at the column's
   quarter points for the texture: a column is 4 multicolour pixels, two
   texels of 2 pixels each. */
static void cast(copro_t *c, float px, float py,
                 float dirx, float diry, float planex, float planey)
{
    for (int col = 0; col < COPRO_COLUMNS; col++) {
        hit_t h[3];
        for (int i = 0; i < 3; i++) {
            const float camx = 2.0f * (col + 0.25f + 0.25f * i) / COPRO_COLUMNS - 1.0f;
            h[i] = ray(c, px, py, dirx + planex * camx, diry + planey * camx);
        }
        const hit_t *m = &h[1], *l = &h[0], *r = &h[2];

        int d = (int)(m->dist * 256.0f + 0.5f);
        if (d < 1) d = 1;
        if (d > 0xFFFF) d = 0xFFFF;
        put16(c, COPRO_RES_DISTLO, COPRO_RES_DISTHI, col, d);
        c->regs[COPRO_RES_TILE + col] = (uint8_t)((m->tile & 0x7F) | (m->side << 7));

        /* Texel under each half. If a half sees another face, use the
           centre ray's face for both. */
        int ul = (int)(m->u * 32.0f), next = 0;
        if (l->tile == m->tile && l->side == m->side) {
            ul = (int)(l->u * 32.0f);
        }
        if (r->tile == l->tile && r->side == l->side && r->tile == m->tile && r->side == m->side) {
            const int step = ((int)(r->u * 32.0f) - ul) & 31;
            next = step >= 1 && step < 16;
        }
        c->regs[COPRO_RES_TEXCOL + col] = (uint8_t)((ul & 31) | (next << 5));
    }
}

/* Does a straight line from a to b cross a wall or a mostly-closed door?
   Sampled every 1/16 tile, which is plenty for 16x16 maps. */
static int line_clear(const copro_t *c, float ax, float ay, float bx, float by)
{
    const float dx = bx - ax, dy = by - ay;
    const float len = sqrtf(dx * dx + dy * dy);
    const int n = (int)(len * 16.0f);
    for (int i = 1; i < n; i++) {
        const float f = (float)i / n;
        const int tx = (int)(ax + dx * f), ty = (int)(ay + dy * f);
        const int tile = map_at(c, tx, ty);
        if (tile && !(is_door(tile) && door_open(c, tile) >= 0.5f)) {
            return 0;
        }
    }
    return 1;
}

/* Camera-space position of each object: where it is across the screen,
   how far away along the view, and whether the player can see it. */
static void objects(copro_t *c, float px, float py,
                    float dirx, float diry, float planex, float planey)
{
    const float inv = 1.0f / (planex * diry - dirx * planey);
    int n = c->regs[COPRO_REG_NOBJ];
    if (n > COPRO_OBJECTS) n = COPRO_OBJECTS;

    for (int i = 0; i < COPRO_OBJECTS; i++) {
        int sx = 0, depth = 0, flags = 0;
        if (i < n) {
            const float ox = fixed88(c, COPRO_REG_OBJS + 4 * i);
            const float oy = fixed88(c, COPRO_REG_OBJS + 4 * i + 2);
            const float rx = ox - px, ry = oy - py;
            const float tx = inv * (diry * rx - dirx * ry);
            const float ty = inv * (-planey * rx + planex * ry);
            if (ty > 0.05f) {
                float x = HALF_W * (1.0f + tx / ty);
                if (x < -32000.0f) x = -32000.0f;
                if (x > 32000.0f) x = 32000.0f;
                sx = (int)x;
                depth = (int)(ty * 256.0f + 0.5f);
                if (depth > 0xFFFF) depth = 0xFFFF;
                flags |= 0x80;
            }
            if (line_clear(c, px, py, ox, oy)) {
                flags |= 0x40;
            }
        }
        put16(c, COPRO_RES_OBJXLO, COPRO_RES_OBJXHI, i, sx);
        put16(c, COPRO_RES_OBJDLO, COPRO_RES_OBJDHI, i, depth);
        c->regs[COPRO_RES_OBJFLG + i] = (uint8_t)flags;
    }
}

void copro_run(copro_t *c, uint8_t cmd)
{
    if (cmd == COPRO_CMD_CAST) {
        const float px = fixed88(c, COPRO_REG_POSX), py = fixed88(c, COPRO_REG_POSY);
        const float a = c->regs[COPRO_REG_ANGLE] * (2.0f * 3.14159265f / 256.0f);
        const float dirx = cosf(a), diry = sinf(a);
        /* Y grows downwards on the map, so the camera plane is the direction
           turned clockwise: screen right is (-sin, cos). */
        const float planex = -diry * FOV_PLANE, planey = dirx * FOV_PLANE;
        cast(c, px, py, dirx, diry, planex, planey);
        objects(c, px, py, dirx, diry, planex, planey);
    }
}
