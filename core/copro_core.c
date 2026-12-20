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
        case COPRO_REG_IMGSEL:
            c->img_sel = value & (COPRO_OBJECTS - 1);
            c->img_pos = 0;
            return 0;
        default:
            /* inputs; results are read-only */
            if (reg < 0x40 || (reg >= COPRO_REG_POSE && reg < COPRO_REG_POSE + COPRO_OBJECTS)) {
                c->regs[reg] = value;
            }
            return 0;
    }
}

uint8_t copro_read(copro_t *c, uint16_t reg, int busy)
{
    if (reg == COPRO_RES_IMGDATA) {
        const uint8_t v = c->img[c->img_sel][c->img_pos];
        if (c->img_pos < COPRO_IMG_BYTES - 1) {
            c->img_pos++;
        }
        return v;
    }
    return copro_peek(c, reg, busy);
}

uint8_t copro_peek(copro_t *c, uint16_t reg, int busy)
{
    if (reg == COPRO_RES_IMGDATA) {
        return c->img[c->img_sel][c->img_pos];
    }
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

/* ---------------------------------------------------------------------
   Enemy sprites. The cyborg is a shape in (u, v): u -1..1 across, v 0..1
   from head to feet. Values: 0 transparent, 1 armour, 2 accent (the
   sprite's own colour, which the C64 sets from the enemy's state),
   3 black. Original placeholder art. */
static int cyborg(float u, float v, int pose)
{
    const float au = fabsf(u);
    if (v < 0.15f && au < 0.32f) {                          /* head */
        return (v > 0.05f && v < 0.10f) ? 2 : 1;            /* visor */
    }
    if (v >= 0.15f && v < 0.185f && au < 0.17f) return 3;   /* neck */
    if (v >= 0.185f && v < 0.50f && au < 0.62f - (v - 0.185f) * 0.55f) {
        if (v < 0.25f && au > 0.34f) return 2;              /* shoulders */
        if (au < 0.17f && v > 0.27f && v < 0.35f) return 2; /* power core */
        return 1;
    }
    if (v >= 0.20f && v < 0.50f && au > 0.66f && au < 1.0f) /* arms */
        return (v > 0.33f && v < 0.36f) ? 3 : 1;            /* elbows */
    if (u > 0.66f && v >= 0.50f && v < 0.58f) return 2;      /* arm cannon */
    if (u < -0.66f && v >= 0.50f && v < 0.55f) return 3;     /* hand */
    if (v >= 0.50f && v < 0.56f && au < 0.50f) return 3;     /* belt */
    {   /* legs: when walking, the lifted one is bent and ends higher */
        const float lift = ((pose == 1 && u < 0) || (pose == 2 && u > 0)) ? 0.07f : 0.0f;
        if (v >= 0.56f && v < 0.95f - lift && au > 0.17f && au < 0.50f)
            return (v > 0.72f - lift && v < 0.76f - lift) ? 2 : 1;   /* knees */
        if (v >= 0.95f - lift && v <= 1.0f - lift && au > 0.17f && au < 0.60f)
            return 3;                                        /* boots */
    }
    return 0;
}

/* Pickups, on the floor. Medkit: light grey case, black edge, a cross in
   the sprite colour (red). Ammo: a black-banded crate with rounds in the
   sprite colour (yellow) standing out of the top. */
static int medkit(float u, float v)
{
    const float au = fabsf(u);
    if (au > 0.88f || v < 0.10f || v > 0.90f) return 3;
    if ((au < 0.16f && v > 0.22f && v < 0.78f) || (au < 0.50f && v > 0.40f && v < 0.60f))
        return 2;
    return 1;
}

static int ammo(float u, float v)
{
    const float au = fabsf(u);
    if (v < 0.34f) {                                         /* rounds */
        if (au > 0.80f) return 0;
        const float k = (u + 0.80f) * 1.875f;                /* 3 rounds */
        const float f = k - floorf(k);
        if (f < 0.15f || f > 0.85f) return 0;
        return v < 0.12f && (f < 0.35f || f > 0.65f) ? 0 : 2; /* pointed */
    }
    if (au > 0.90f || v > 0.92f || (v > 0.34f && v < 0.42f)) return 3;
    if (v > 0.60f && v < 0.68f) return 3;                     /* band */
    return 1;
}

/* Shapes by pose value: 0-2 cyborg standing / left leg up / right leg up,
   3 medkit, 4 ammo. Height in walls, width / height in hi-res pixels. */
#define SHAPE_MEDKIT 3
#define SHAPE_AMMO   4
static const float shape_height[5] = { 0.75f, 0.75f, 0.75f, 0.22f, 0.26f };
static const float shape_aspect[5] = { 0.55f, 0.55f, 0.55f, 1.40f, 1.20f };

static int shape(int s, float u, float v)
{
    if (s == SHAPE_MEDKIT) return medkit(u, v);
    if (s == SHAPE_AMMO) return ammo(u, v);
    return cyborg(u, v, s);
}

#define WALL_PIX    240.0f  /* wall height in pixels at 1 tile (C64: 4 * 60) */
#define VIEW_TOP    51      /* raster line of the first row of the view */
#define HORIZON_PX  96      /* view row of the horizon */
#define SPR_ROWS    42      /* two sprites stacked */

/* Draw object i at its exact size into two stacked 12 x 21 multicolour
   sprites, feet on the floor line, with every pixel column that is behind
   the C64's wall in that screen column left empty. */
static void sprite_image(copro_t *c, int i, float sx, float depth)
{
    uint8_t *img = c->img[i];
    const int s = c->regs[COPRO_REG_POSE + i] % 5;
    const float aspect = shape_aspect[s];
    float fh = shape_height[s] * WALL_PIX / depth;           /* pixels tall */
    /* Expanded when too tall (42 rows) or too wide (12 MC pixels = 24) */
    const int m = (fh > SPR_ROWS || fh * aspect > 24.0f) ? 2 : 1;
    int any = 0;

    if (fh > SPR_ROWS * 2) fh = SPR_ROWS * 2;               /* sprite limit */
    if (fh * aspect > 48.0f) fh = 48.0f / aspect;
    const float rows = fh / m;                               /* sprite rows */
    const float half_w = aspect * fh / 4.0f / m;             /* in MC pixels */
    const int left = (int)floorf(sx) - 12 * m;               /* hi-res x */
    const float floor_px = HORIZON_PX + WALL_PIX / 2.0f / depth;
    int by = (int)lrintf(VIEW_TOP + floor_px) - 21 * m;
    if (by > 250) by = 250;

    memset(img, 0, COPRO_IMG_BYTES);
    for (int x = 0; x < 12; x++) {
        /* Screen column under this pixel column: is the wall nearer? */
        const int hx = left + (2 * x + 1) * m;
        if (hx < 0 || hx >= 320) continue;
        const int col = hx / 8;
        const int wall = c->regs[COPRO_RES_DISTLO + col] | c->regs[COPRO_RES_DISTHI + col] << 8;
        if (wall <= depth * 256.0f) continue;
        const float u = (x + 0.5f - 6.0f) / half_w;
        if (fabsf(u) > 1.0f) continue;
        for (int y = 0; y < SPR_ROWS; y++) {
            const float fy = y + 0.5f - (SPR_ROWS - rows);   /* bottom aligned */
            if (fy < 0) continue;
            const int p = shape(s, u, fy / rows);
            if (!p) continue;
            any = 1;
            const int byte = (y < 21 ? 0 : 63) + (y % 21) * 3 + x / 4;
            img[byte] |= (uint8_t)(p << (6 - 2 * (x % 4)));
        }
    }
    {
        const int vx = left + 24;
        c->regs[COPRO_RES_SPRXLO + i] = (uint8_t)vx;
        c->regs[COPRO_RES_SPRXHI + i] = (uint8_t)((vx >> 8) & 1);
        c->regs[COPRO_RES_SPRBY + i] = (uint8_t)by;
        c->regs[COPRO_RES_SPRTY + i] = (uint8_t)(by - 21 * m);
        c->regs[COPRO_RES_SPRFLG + i] = (uint8_t)((any && vx > 0 && vx < 344 ? 0x80 : 0) | (m == 2));
    }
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
        c->regs[COPRO_RES_SPRFLG + i] = 0;      /* no image unless drawn */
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
                if (ty > 0.3f && ty < 16.0f) {
                    sprite_image(c, i, x, ty);
                }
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
