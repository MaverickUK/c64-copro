/*
 * copro_core.c - coprocessor logic: register file, map store, ray caster,
 * object transform and line of sight.
 *
 * Only the heavy maths lives here. The C64 owns the game: it keeps the map,
 * player, doors and enemies, runs movement, collision and AI, turns
 * distances into sizes and draws the screen.
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "copro_core.h"

#define FOV_PLANE 0.66f   /* camera plane half-width: about 66 degrees */
#define HALF_W    160.0f  /* half the screen width in pixels */

void copro_reset(copro_t *c)
{
    memset(c, 0, sizeof(*c));
    c->rng = 0x12345678u;
}

static void emit(copro_t *c, int type, float x, float y, float z);
static float fixed88(const copro_t *c, int reg);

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
        case COPRO_RES_PCOUNT:
            c->plot_pos = 0;
            return 0;
        case COPRO_REG_EMIT:
            emit(c, value, fixed88(c, COPRO_REG_EMITX), fixed88(c, COPRO_REG_EMITX + 2),
                 c->regs[COPRO_REG_EMITZ] / 255.0f);
            return 0;
        case COPRO_REG_EMITHIT:
            emit(c, value, c->hitx, c->hity, c->regs[COPRO_REG_EMITZ] / 255.0f);
            return 0;
        default:
            /* inputs; results are read-only */
            if (reg < 0x40 || (reg >= COPRO_REG_POSE && reg < COPRO_REG_POSE + COPRO_OBJECTS) ||
                (reg >= COPRO_REG_DT && reg < COPRO_RES_PCOUNT)) {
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
    if (reg == COPRO_RES_PDATA) {
        const uint8_t v = c->plot[c->plot_pos];
        if (c->plot_pos < COPRO_PLOT_MAX * 3 - 1) {
            c->plot_pos++;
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
    if (reg == COPRO_RES_PDATA) {
        return c->plot[c->plot_pos];
    }
    switch (reg) {
        case COPRO_RES_PCOUNT:  return c->nplot;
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
    if (u > 0.66f && u < 1.0f && v >= 0.50f && v < 0.58f) return 2;      /* arm cannon */
    if (u < -0.66f && u > -1.0f && v >= 0.50f && v < 0.55f) return 3;     /* hand */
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

/* Death, in four frames: the cyborg recoils, buckles at the knees, slumps
   sideways onto them and lies in a heap. Frames 0-2 bend the standing
   shape: the head and torso keep their size and lean over (a shear), the
   legs fold (squeezed and splayed). Frame 3 is the wreck on its side. */
static const float die_torso[3] = { 0.56f, 0.56f, 0.40f };  /* cyborg v units */
static const float die_legs[3]  = { 0.44f, 0.24f, 0.14f };
static const float die_lean[3]  = { -0.25f, 0.60f, 0.90f }; /* head vs hips, in u */
static const float die_splay[3] = { 1.0f, 1.25f, 1.5f };
static const float die_wide[3]  = { 1.13f, 1.30f, 1.45f };  /* box width / standing */

static int death(float u, float v, int k)
{
    if (k >= 3) {                                /* the wreck, on the floor */
        if (u > 0.05f && u < 0.20f && v < 0.35f)
            return v < 0.12f ? 2 : 1;            /* an arm up, cannon still lit */
        if (u > -0.95f && u < -0.60f && v > 0.45f)
            return (u > -0.85f && u < -0.75f) ? 2 : 1;   /* head, visor */
        if (u > -0.50f && u < 0.25f && v > 0.35f) {
            if (v < 0.45f) return 3;             /* torn edge */
            return (u > -0.20f && u < -0.05f && v > 0.55f && v < 0.80f) ? 2 : 1;
        }
        if (u > 0.30f && u < 1.0f && v > 0.60f) {        /* legs */
            if (v > 0.76f && v < 0.82f) return 0;
            return u > 0.86f ? 3 : 1;
        }
        return 0;
    }
    const float y = v * (die_torso[k] + die_legs[k]);
    const float cu = u * die_wide[k];
    if (y < die_torso[k]) {
        const float t = y / die_torso[k];        /* 0 head .. 1 hips */
        return cyborg(cu + die_lean[k] * (0.5f - t), t * 0.56f, 0);
    }
    return cyborg((cu - die_lean[k] * 0.5f) / die_splay[k],
                  0.56f + (y - die_torso[k]) / die_legs[k] * 0.44f, 0);
}

/* Shapes by pose value: 0-2 cyborg standing / left leg up / right leg up,
   3 medkit, 4 ammo, 5-8 cyborg dying. Height in walls, width / height in
   hi-res pixels (a dying frame: standing width x die_wide / its height). */
#define SHAPE_MEDKIT 3
#define SHAPE_AMMO   4
#define SHAPE_DIE    5
#define SHAPES       9
#define CYB_W        (0.55f * 0.75f)             /* standing width, walls */
static const float shape_height[SHAPES] = {
    0.75f, 0.75f, 0.75f, 0.22f, 0.26f, 0.75f, 0.60f, 0.405f, 0.18f };
static const float shape_aspect[SHAPES] = {
    0.55f, 0.55f, 0.55f, 1.40f, 1.20f,
    CYB_W * 1.13f / 0.75f, CYB_W * 1.30f / 0.60f, CYB_W * 1.45f / 0.405f, 2.0f };

static int shape(int s, float u, float v)
{
    if (s == SHAPE_MEDKIT) return medkit(u, v);
    if (s == SHAPE_AMMO) return ammo(u, v);
    if (s >= SHAPE_DIE) return death(u, v, s - SHAPE_DIE);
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
    const int s = c->regs[COPRO_REG_POSE + i] % SHAPES;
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
            {   /* which way the player is from here, for aimed shots */
                const float len = sqrtf(rx * rx + ry * ry);
                if (len > 0.001f) {
                    c->regs[COPRO_RES_AIMX + i] = (uint8_t)(int8_t)lrintf(-rx / len * 127.0f);
                    c->regs[COPRO_RES_AIMY + i] = (uint8_t)(int8_t)lrintf(-ry / len * 127.0f);
                }
            }
        }
        put16(c, COPRO_RES_OBJXLO, COPRO_RES_OBJXHI, i, sx);
        put16(c, COPRO_RES_OBJDLO, COPRO_RES_OBJDHI, i, depth);
        c->regs[COPRO_RES_OBJFLG + i] = (uint8_t)flags;
    }
}


/* ---------------------------------------------------------------------
   Particles. Bursts are emitted by the C64 (EMIT, EMITHIT); each cast
   moves them by the game ticks since the last one (DT), then projects
   them, and the plasma bolts the C64 moves, into a list of plots: column,
   row pair and pixel, with a colour. Plots behind a wall are left out. */

static float frand(copro_t *c)               /* 0 .. 1 */
{
    uint32_t x = c->rng;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    c->rng = x;
    return (x >> 8) * (1.0f / 16777216.0f);
}

static void add(copro_t *c, int type, float x, float y, float z,
                float vx, float vy, float vz, int life)
{
    int best = 0, oldest = -1;
    for (int i = 0; i < COPRO_PART_MAX; i++) {
        if (!c->part[i].life) { best = i; oldest = 1000; break; }
        if (c->part[i].age > oldest) { oldest = c->part[i].age; best = i; }
    }
    c->part[best].x = x; c->part[best].y = y; c->part[best].z = z;
    c->part[best].vx = vx; c->part[best].vy = vy; c->part[best].vz = vz;
    c->part[best].type = (uint8_t)type;
    c->part[best].age = 0;
    c->part[best].life = (uint8_t)life;
}

static void burst(copro_t *c, int type, float x, float y, float z,
                  int n, float speed, float up, int life, int spread)
{
    for (int i = 0; i < n; i++) {
        const float a = frand(c) * 6.2831853f, s = speed * (0.3f + frand(c));
        add(c, type, x, y, z, cosf(a) * s, sinf(a) * s, up * (frand(c) - 0.3f) * 2.0f,
            life + (int)(frand(c) * spread));
    }
}

#define P_DEBRIS 1
#define P_SPARK  2
#define P_DUST   3
#define P_PLASMA 4
#define P_TRAIL  5

static void emit(copro_t *c, int type, float x, float y, float z)
{
    switch (type) {
        case COPRO_FX_EXPLODE:
            burst(c, P_DEBRIS, x, y, z, 18, 0.035f, 0.045f, 28, 16);
            burst(c, P_SPARK, x, y, z, 12, 0.070f, 0.050f, 8, 6);
            break;
        case COPRO_FX_PUFF: {
            /* a little back towards the player, so it is in front of the wall */
            const float px = fixed88(c, COPRO_REG_POSX), py = fixed88(c, COPRO_REG_POSY);
            const float dx = px - x, dy = py - y, l = sqrtf(dx * dx + dy * dy) + 0.001f;
            burst(c, P_DUST, x + dx / l * 0.08f, y + dy / l * 0.08f, z, 12, 0.018f, 0.022f, 14, 10);
            break;
        }
        case COPRO_FX_PLASMA:
            burst(c, P_PLASMA, x, y, z, 10, 0.050f, 0.030f, 7, 6);
            break;
    }
}

static int solid(const copro_t *c, float x, float y)
{
    const int t = map_at(c, (int)floorf(x), (int)floorf(y));
    return t && !(is_door(t) && door_open(c, t) > 0.6f);
}

static void move_particles(copro_t *c, int ticks)
{
    for (int t = 0; t < ticks; t++) {
        for (int i = 0; i < COPRO_PART_MAX; i++) {
            typeof(c->part[0]) *p = &c->part[i];
            if (!p->life) continue;
            if (++p->age >= p->life) { p->life = 0; continue; }
            if (p->type == P_TRAIL) continue;
            const float g = p->type == P_DEBRIS ? 0.004f : p->type == P_DUST ? 0.0005f : 0.002f;
            p->vz -= g;
            if (solid(c, p->x + p->vx, p->y)) p->vx = -p->vx * 0.5f;
            if (solid(c, p->x, p->y + p->vy)) p->vy = -p->vy * 0.5f;
            p->x += p->vx; p->y += p->vy; p->z += p->vz;
            if (p->z < 0.0f) {                  /* bounce on the floor */
                p->z = 0.0f; p->vz = -p->vz * 0.35f;
                p->vx *= 0.6f; p->vy *= 0.6f;
            }
            if (p->z > 1.0f) { p->z = 1.0f; p->vz = -p->vz * 0.5f; }
        }
    }
}

/* Colour by type and how far through its life (0..7). */
static const uint8_t ramp[6][8] = {
    { 0, 0, 0, 0, 0, 0, 0, 0 },
    { 1, 7, 7, 8, 8, 2, 9, 11 },            /* debris: white hot to embers */
    { 1, 1, 7, 7, 7, 8, 8, 2 },             /* sparks */
    { 1, 15, 15, 12, 12, 12, 11, 11 },      /* dust */
    { 1, 1, 3, 3, 14, 14, 6, 6 },           /* plasma */
    { 3, 14, 14, 14, 6, 6, 6, 6 },          /* bolt trail */
};

static void plot(copro_t *c, float px, float py, float dirx, float diry,
                 float planex, float planey, float x, float y, float z, int colour, int size)
{
    const float inv = 1.0f / (planex * diry - dirx * planey);
    const float rx = x - px, ry = y - py;
    const float ty = inv * (-planey * rx + planex * ry);
    if (ty < 0.15f) return;
    const float tx = inv * (diry * rx - dirx * ry);
    const float sx = HALF_W * (1.0f + tx / ty);
    const float r = 48.0f + (0.5f - z) * 120.0f / ty;
    for (int dy = -size; dy <= size; dy++) {
        for (int dx = -size; dx <= size; dx++) {
            if (abs(dx) + abs(dy) > size) continue;
            const int hx = (int)floorf(sx) + dx * 2, row = (int)floorf(r) + dy;
            if (hx < 0 || hx >= 320 || row < 0 || row > 95) continue;
            const int col = hx >> 3;
            const int wall = c->regs[COPRO_RES_DISTLO + col] | c->regs[COPRO_RES_DISTHI + col] << 8;
            if (wall <= ty * 256.0f) continue;
            if (c->nplot >= COPRO_PLOT_MAX) return;
            uint8_t *o = &c->plot[c->nplot++ * 3];
            o[0] = (uint8_t)col;
            o[1] = (uint8_t)row;
            o[2] = (uint8_t)(((hx & 7) >> 1) | (size && !dx && !dy ? 1 : colour) << 2);  /* hot centre */
        }
    }
}

static void particles(copro_t *c, float px, float py,
                      float dirx, float diry, float planex, float planey)
{
    int nb = c->regs[COPRO_REG_NBOLT];
    if (nb > 4) nb = 4;
    move_particles(c, c->regs[COPRO_REG_DT] > 8 ? 8 : c->regs[COPRO_REG_DT]);
    c->nplot = 0;
    c->plot_pos = 0;
    for (int b = 0; b < nb; b++) {            /* bolts first: they matter most */
        const float bx = fixed88(c, COPRO_REG_BOLTS + 4 * b), by = fixed88(c, COPRO_REG_BOLTS + 4 * b + 2);
        const float rx = bx - px, ry = by - py;
        const float d = rx * dirx + ry * diry;
        plot(c, px, py, dirx, diry, planex, planey, bx, by, 0.45f, 3, d < 2.5f ? 2 : 1);
        add(c, P_TRAIL, bx, by, 0.45f, 0, 0, 0, 5);
    }
    for (int i = 0; i < COPRO_PART_MAX; i++) {
        const typeof(c->part[0]) *p = &c->part[i];
        if (!p->life || p->type > P_TRAIL) continue;
        const int stage = p->age * 8 / p->life;
        plot(c, px, py, dirx, diry, planex, planey, p->x, p->y, p->z, ramp[p->type][stage & 7], 0);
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
        {   /* where a shot down the middle of the view meets a wall */
            const hit_t h = ray(c, px, py, dirx, diry);
            c->hitx = px + dirx * h.dist;
            c->hity = py + diry * h.dist;
        }
        particles(c, px, py, dirx, diry, planex, planey);
    }
}
