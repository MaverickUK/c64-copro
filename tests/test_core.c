/* Host tests for core/copro_core.c: cc -O1 -o test_core tests/test_core.c core/copro_core.c -lm */
#include <stdio.h>
#include <stdlib.h>

#include "../core/copro_core.h"

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL %s:%d: ", __FILE__, __LINE__); \
    printf(__VA_ARGS__); printf("\n"); failures++; } } while (0)

static copro_t c;

static void set88(int reg, float v) { int f = (int)(v * 256); copro_write(&c, reg, f & 255); copro_write(&c, reg + 1, f >> 8); }
static float dist(int col) { return (copro_read(&c, 0x80 + col, 0) | copro_read(&c, 0xA8 + col, 0) << 8) / 256.0f; }
static int tile(int col) { return copro_read(&c, 0xD0 + col, 0); }
static int objx(int i) { return (short)(copro_read(&c, 0x40 + i, 0) | copro_read(&c, 0x48 + i, 0) << 8); }
static float objd(int i) { return (copro_read(&c, 0x50 + i, 0) | copro_read(&c, 0x58 + i, 0) << 8) / 256.0f; }
static int objf(int i) { return copro_read(&c, 0x60 + i, 0); }
static int texu(int col) { return copro_read(&c, COPRO_RES_TEXCOL + col, 0) & 31; }
static int texd(int col) { return copro_read(&c, COPRO_RES_TEXCOL + col, 0) >> 5; }
static int image_pixels(int i)
{
    int n = 0;
    copro_write(&c, COPRO_REG_IMGSEL, i);
    for (int k = 0; k < COPRO_IMG_BYTES; k++) {
        const int b = copro_read(&c, COPRO_RES_IMGDATA, 0);
        for (int p = 0; p < 4; p++) n += ((b >> (2 * p)) & 3) != 0;
    }
    return n;
}
static void cast(void) { copro_run(&c, copro_write(&c, COPRO_REG_CMD, COPRO_CMD_CAST)); }

int main(void)
{
    copro_reset(&c);
    /* Box with a door at (5,2) whose face is on x = 5.5, wall at x = 8. */
    copro_write(&c, COPRO_REG_MAPADDR, 0);
    for (int y = 0; y < 16; y++)
        for (int x = 0; x < 16; x++) {
            int t = (x == 0 || y == 0 || x == 15 || y == 15 || x == 8) ? 1 : 0;
            if (x == 5 && y == 2) t = 0x40;     /* door 0 */
            copro_write(&c, COPRO_REG_MAPDATA, t);
        }
    set88(COPRO_REG_POSX, 2.5f);
    set88(COPRO_REG_POSY, 2.5f);
    copro_write(&c, COPRO_REG_ANGLE, 0);       /* east */

    /* Closed door: the middle columns stop at the door plane, 3 tiles away. */
    copro_write(&c, COPRO_REG_DOORS, 0);
    cast();
    CHECK(dist(20) > 2.95f && dist(20) < 3.05f, "closed door dist %.3f", dist(20));
    CHECK((tile(20) & 0x7F) == 0x40, "closed door tile %02x", tile(20));
    CHECK(!(tile(20) & 0x80), "x-face door is the lit side");

    /* Fully open: rays pass through to the wall at x = 8. */
    copro_write(&c, COPRO_REG_DOORS, 255);
    cast();
    CHECK(dist(20) > 5.4f && dist(20) < 5.6f, "open door dist %.3f", dist(20));

    /* Texture: the wall at x = 8 is hit at y = 2.5 in the middle of the
       screen, u = 16 of 32, and u grows to the right. Near the edge of the
       view a column spans more than one texel, so the right half shows u+1. */
    CHECK(texu(20) >= 16 && texu(20) <= 17, "u at centre %d", texu(20));
    CHECK(texu(22) > texu(20), "u grows to the right: %d %d", texu(20), texu(22));
    CHECK(copro_read(&c, COPRO_REG_VERSION, 0) == 7, "version");

    /* Half open: the door slides to the high-Y side, so the right of the
       screen (rays heading +Y) still sees it and the left sees through. */
    copro_write(&c, COPRO_REG_DOORS, 128);
    cast();
    CHECK(dist(22) < 3.1f, "half-open door, right of centre %.3f", dist(22));
    CHECK(dist(17) > 5.0f, "half-open door, left of centre %.3f", dist(17));

    /* Objects: straight ahead, to the right (+Y), behind, behind a wall. */
    copro_write(&c, COPRO_REG_DOORS, 0);
    copro_write(&c, COPRO_REG_NOBJ, 4);
    set88(0x20, 4.5f);  set88(0x22, 2.5f);
    set88(0x24, 4.5f);  set88(0x26, 3.5f);
    set88(0x28, 1.5f);  set88(0x2A, 2.5f);
    set88(0x2C, 10.5f); set88(0x2E, 2.5f);
    cast();
    CHECK(objx(0) > 155 && objx(0) < 165, "ahead: x %d", objx(0));
    CHECK(objd(0) > 1.95f && objd(0) < 2.05f, "ahead: depth %.3f", objd(0));
    CHECK((objf(0) & 0xC0) == 0xC0, "ahead: flags %02x", objf(0));
    CHECK(objx(1) > 200, "right of view: x %d", objx(1));
    CHECK(!(objf(2) & 0x80), "behind: flags %02x", objf(2));
    CHECK((objf(3) & 0xC0) == 0x80, "behind wall: in front but no sight, flags %02x", objf(3));

    /* Line of sight through a door: blocked closed, clear when open. */
    set88(0x20, 6.5f); set88(0x22, 2.5f);
    cast();
    CHECK(!(objf(0) & 0x40), "sight through closed door");
    copro_write(&c, COPRO_REG_DOORS, 255);
    cast();
    CHECK(objf(0) & 0x40, "sight through open door");

    /* Facing south (+Y) at the wall y = 15: screen right is -X, and u still
       grows to the right. Close to a wall a column is under one texel. */
    copro_write(&c, COPRO_REG_NOBJ, 0);
    copro_write(&c, COPRO_REG_ANGLE, 64);
    set88(COPRO_REG_POSY, 12.5f);
    cast();
    CHECK(texu(25) > texu(20), "south face, u grows to the right: %d %d", texu(20), texu(25));
    set88(COPRO_REG_POSX, 2.5f);
    set88(COPRO_REG_POSY, 14.6f);
    cast();
    CHECK(!texd(20), "close up: one texel per column");
    CHECK(texu(21) >= texu(20), "close up: u %d %d", texu(20), texu(21));

    /* Doors: the panel's texture moves with the door. */
    set88(COPRO_REG_POSY, 2.5f);
    copro_write(&c, COPRO_REG_ANGLE, 0);
    copro_write(&c, COPRO_REG_DOORS, 0);
    cast();
    const int closed_u = texu(22);
    copro_write(&c, COPRO_REG_DOORS, 64);
    cast();
    CHECK((tile(22) & 0x7F) == 0x40, "quarter open door still hit");
    CHECK(texu(22) < closed_u, "door texture slides: %d -> %d", closed_u, texu(22));

    /* Sprite images: one cyborg 3.5 tiles ahead, then the same one partly
       behind the closed door at (5, 2). */
    set88(COPRO_REG_POSX, 2.5f);
    set88(COPRO_REG_POSY, 2.5f);
    copro_write(&c, COPRO_REG_ANGLE, 0);
    copro_write(&c, COPRO_REG_NOBJ, 1);
    copro_write(&c, COPRO_REG_DOORS, 255);
    set88(0x20, 6.0f); set88(0x22, 3.2f);
    cast();
    int open_px = image_pixels(0);
    CHECK(copro_read(&c, COPRO_RES_SPRFLG, 0) & 0x80, "image shown");
    CHECK(open_px > 40, "image drawn: %d pixels", open_px);
    CHECK(copro_read(&c, COPRO_RES_SPRBY, 0) - copro_read(&c, COPRO_RES_SPRTY, 0) == 21 *
          ((copro_read(&c, COPRO_RES_SPRFLG, 0) & 1) + 1), "sprites stacked");
    copro_write(&c, COPRO_REG_DOORS, 0);
    cast();
    int closed_px = image_pixels(0);
    CHECK(closed_px > 0 && closed_px < open_px, "clipped by the door: %d of %d", closed_px, open_px);
    copro_write(&c, COPRO_REG_POSE, 1);
    copro_write(&c, COPRO_REG_DOORS, 255);
    cast();
    CHECK(image_pixels(0) != open_px, "walking pose differs");
    for (int sh = 3; sh <= 4; sh++) {   /* pickups: on the floor, lower */
        copro_write(&c, COPRO_REG_POSE, sh);
        cast();
        CHECK(copro_read(&c, COPRO_RES_SPRFLG, 0) & 0x80, "pickup %d shown", sh);
        CHECK(image_pixels(0) > 10, "pickup %d drawn: %d", sh, image_pixels(0));
    }
    {   /* dying: each frame drawn, each lower than the one before, feet
           (the bottom sprite row) staying on the floor */
        int last_top = -1;
        for (int sh = 5; sh <= 8; sh++) {
            copro_write(&c, COPRO_REG_POSE, sh);
            cast();
            int top = -1;
            for (int y = 0; y < 42 && top < 0; y++)
                for (int b = 0; b < 3; b++)
                    if (c.img[0][(y < 21 ? 0 : 63) + (y % 21) * 3 + b]) top = y;
            CHECK(image_pixels(0) > 10, "dying frame %d drawn: %d", sh, image_pixels(0));
            CHECK(top >= last_top, "dying frame %d lower: %d after %d", sh, top, last_top);
            last_top = top;
        }
        CHECK(last_top > 30, "the wreck is on the floor: top row %d", last_top);
    }
    set88(0x20, 3.0f); set88(0x22, 2.5f);   /* close: capped to fit */
    cast();
    CHECK(copro_read(&c, COPRO_RES_SPRFLG, 0) == 0x81, "close pickup expanded and shown");
    copro_write(&c, COPRO_REG_POSE, 0);
    copro_write(&c, COPRO_REG_NOBJ, 0);
    cast();
    CHECK(!(copro_read(&c, COPRO_RES_SPRFLG, 0) & 0x80), "no object, no image");

    /* Particles: a burst 3 tiles ahead shows; one behind the wall at
       x = 8 doesn't; they die out; a bolt is drawn. */
    set88(COPRO_REG_POSX, 2.5f);
    set88(COPRO_REG_POSY, 2.5f);
    copro_write(&c, COPRO_REG_ANGLE, 0);
    copro_write(&c, COPRO_REG_NOBJ, 1);
    set88(0x20, 6.0f); set88(0x22, 2.5f);
    copro_write(&c, COPRO_REG_DOORS, 255);
    copro_write(&c, COPRO_REG_DT, 1);
    set88(COPRO_REG_EMITX, 5.5f); set88(COPRO_REG_EMITX + 2, 2.5f);
    copro_write(&c, COPRO_REG_EMITZ, 100);
    copro_write(&c, COPRO_REG_EMIT, COPRO_FX_EXPLODE);
    cast();
    const int nburst = copro_read(&c, COPRO_RES_PCOUNT, 0);
    CHECK(nburst > 15, "burst plotted: %d", nburst);
    copro_write(&c, COPRO_RES_PCOUNT, 0);
    int ok = 1;
    for (int i = 0; i < nburst; i++) {
        const int col = copro_read(&c, COPRO_RES_PDATA, 0), row = copro_read(&c, COPRO_RES_PDATA, 0);
        copro_read(&c, COPRO_RES_PDATA, 0);
        if (col > 39 || row > 95) ok = 0;
    }
    CHECK(ok, "plots on screen");
    CHECK((int8_t)copro_read(&c, COPRO_RES_AIMX, 0) < -120, "object aims back at the player: %d",
          (int8_t)copro_read(&c, COPRO_RES_AIMX, 0));
    copro_write(&c, COPRO_REG_DT, 8);
    for (int i = 0; i < 8; i++) cast();
    CHECK(copro_read(&c, COPRO_RES_PCOUNT, 0) == 0, "burst died out: %d", copro_read(&c, COPRO_RES_PCOUNT, 0));
    copro_write(&c, COPRO_REG_DOORS, 0);            /* closed door at (5, 2) */
    set88(COPRO_REG_EMITX, 6.5f);
    copro_write(&c, COPRO_REG_DT, 1);
    copro_write(&c, COPRO_REG_EMIT, COPRO_FX_PLASMA);
    cast();
    CHECK(copro_read(&c, COPRO_RES_PCOUNT, 0) == 0, "burst behind the door hidden: %d",
          copro_read(&c, COPRO_RES_PCOUNT, 0));
    copro_write(&c, COPRO_REG_NBOLT, 1);
    set88(COPRO_REG_BOLTS, 4.0f); set88(COPRO_REG_BOLTS + 2, 2.5f);
    cast();
    CHECK(copro_read(&c, COPRO_RES_PCOUNT, 0) >= 5, "bolt drawn: %d", copro_read(&c, COPRO_RES_PCOUNT, 0));
    copro_write(&c, COPRO_REG_NBOLT, 0);

    printf(failures ? "%d failure(s)\n" : "all core tests passed\n", failures);
    return failures != 0;
}
