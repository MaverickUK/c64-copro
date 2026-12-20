/*
 * copro_cart.c - VICE model of the C64 coprocessor cartridge.
 *
 * An I/O-only cartridge in $DE00-$DEFF (I/O1) and $DF00-$DFFF (I/O2). All behaviour comes from
 * copro_core.c, which is the same code the RP2350 firmware will run. This
 * file only adds bus glue and a model of how long a command takes.
 *
 * Enable with:  x64sc -copro
 * Busy time:    x64sc -coprocycles <n>   (C64 cycles a cast takes, default 400)
 */

#include "vice.h"

#include <stdio.h>

#include "c64cart.h"
#include "cartio.h"
#include "cartridge.h"
#include "cmdline.h"
#include "export.h"
#include "maincpu.h"
#include "monitor.h"
#include "resources.h"
#include "copro_cart.h"

#include "copro_core.c"

static copro_t copro;
static int copro_enabled = 0;
static int copro_busy_cycles = 400;
static CLOCK copro_busy_until = 0;

static void copro_io_store(uint16_t addr, uint8_t value);
static uint8_t copro_io_read(uint16_t addr);
static uint8_t copro_io_peek(uint16_t addr);
static int copro_io_dump(void);
static uint8_t copro_io2_read(uint16_t addr);
static void copro_io2_store(uint16_t addr, uint8_t value);
static uint8_t copro_io2_peek(uint16_t addr);

static io_source_t copro_device = {
    CARTRIDGE_NAME_COPRO,   /* name of the device */
    IO_DETACH_RESOURCE,     /* detach by resource on a read collision */
    "COPRO",                /* resource to set to '0' */
    0xde00, 0xdeff, 0xff,   /* the whole of I/O1 */
    1,                      /* reads are always valid */
    copro_io_store,
    NULL,                   /* no poke function */
    copro_io_read,
    copro_io_peek,
    copro_io_dump,
    CARTRIDGE_COPRO,
    IO_PRIO_NORMAL,
    0,
    IO_MIRROR_NONE
};

/* I/O2 holds more results (protocol 3): per-column texture coordinates. */
static io_source_t copro_device2 = {
    CARTRIDGE_NAME_COPRO,
    IO_DETACH_RESOURCE,
    "COPRO",
    0xdf00, 0xdfff, 0xff,
    1,
    copro_io2_store,
    NULL,
    copro_io2_read,
    copro_io2_peek,
    copro_io_dump,
    CARTRIDGE_COPRO,
    IO_PRIO_NORMAL,
    0,
    IO_MIRROR_NONE
};

static io_source_list_t *copro_list_item = NULL;
static io_source_list_t *copro_list_item2 = NULL;

static export_resource_t export_res = {
    CARTRIDGE_NAME_COPRO, 0, 0, &copro_device, &copro_device2, CARTRIDGE_COPRO
};

static int copro_is_busy(void)
{
    return maincpu_clk < copro_busy_until;
}

static void copro_io_store(uint16_t addr, uint8_t value)
{
    /* VICE passes the address masked to the low 8 bits. */
    uint8_t cmd = copro_write(&copro, (uint8_t)addr, value);

    if (cmd) {
        /* The work is done at once; the status register reports busy for
           as long as the real coprocessor would take. */
        copro_run(&copro, cmd);
        copro_busy_until = maincpu_clk + (CLOCK)copro_busy_cycles;
    }
}

static uint8_t copro_io_read(uint16_t addr)
{
    return copro_read(&copro, (uint8_t)addr, copro_is_busy());
}

static void copro_io2_store(uint16_t addr, uint8_t value)
{
    copro_write(&copro, (uint16_t)(0x100 | (addr & 0xff)), value);   /* read-only: ignored */
}

static uint8_t copro_io2_read(uint16_t addr)
{
    return copro_read(&copro, (uint16_t)(0x100 | (addr & 0xff)), copro_is_busy());
}

/* The monitor's view: reading the image port here must not advance it. */
static uint8_t copro_io2_peek(uint16_t addr)
{
    return copro_peek(&copro, (uint16_t)(0x100 | (addr & 0xff)), copro_is_busy());
}

static uint8_t copro_io_peek(uint16_t addr)
{
    return copro_peek(&copro, (uint8_t)addr, copro_is_busy());
}

static int copro_io_dump(void)
{
    mon_out("Coprocessor: pos %d.%03d,%d.%03d angle %d, %s\n",
            copro.regs[1], copro.regs[0] * 1000 / 256,
            copro.regs[3], copro.regs[2] * 1000 / 256,
            copro.regs[4], copro_is_busy() ? "busy" : "idle");
    return 0;
}

/* ---------------------------------------------------------------------*/

static int set_copro_enabled(int value, void *param)
{
    int val = value ? 1 : 0;

    if (!copro_enabled && val) {
        if (export_add(&export_res) < 0) {
            return -1;
        }
        copro_list_item = io_source_register(&copro_device);
        copro_list_item2 = io_source_register(&copro_device2);
        copro_reset(&copro);
        copro_enabled = 1;
    } else if (copro_enabled && !val) {
        if (copro_list_item != NULL) {
            export_remove(&export_res);
            io_source_unregister(copro_list_item);
            io_source_unregister(copro_list_item2);
            copro_list_item = NULL;
            copro_list_item2 = NULL;
        }
        copro_enabled = 0;
    }
    return 0;
}

static int set_copro_cycles(int value, void *param)
{
    copro_busy_cycles = value < 0 ? 0 : value;
    return 0;
}

static const resource_int_t resources_int[] = {
    { "COPRO", 0, RES_EVENT_STRICT, (resource_value_t)0,
      &copro_enabled, set_copro_enabled, NULL },
    { "COPROcycles", 400, RES_EVENT_NO, NULL,
      &copro_busy_cycles, set_copro_cycles, NULL },
    RESOURCE_INT_LIST_END
};

int copro_resources_init(void)
{
    return resources_register_int(resources_int);
}

void copro_resources_shutdown(void)
{
}

static const cmdline_option_t cmdline_options[] =
{
    { "-copro", SET_RESOURCE, CMDLINE_ATTRIB_NONE,
      NULL, NULL, "COPRO", (resource_value_t)1,
      NULL, "Enable the coprocessor cartridge" },
    { "+copro", SET_RESOURCE, CMDLINE_ATTRIB_NONE,
      NULL, NULL, "COPRO", (resource_value_t)0,
      NULL, "Disable the coprocessor cartridge" },
    { "-coprocycles", SET_RESOURCE, CMDLINE_ATTRIB_NEED_ARGS,
      NULL, NULL, "COPROcycles", NULL,
      "<cycles>", "C64 cycles a coprocessor command stays busy" },
    CMDLINE_LIST_END
};

int copro_cmdline_options_init(void)
{
    return cmdline_register_options(cmdline_options);
}

void copro_cart_reset(void)
{
    if (copro_enabled) {
        copro_reset(&copro);
        copro_busy_until = 0;
    }
}
