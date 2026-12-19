#!/bin/sh
# Add the coprocessor cartridge to an unpacked VICE 3.10 source tree.
# Usage: vice/apply.sh /path/to/vice-3.10
set -e
here=$(cd "$(dirname "$0")" && pwd)
vice=${1:?usage: apply.sh /path/to/vice-3.10}
src=$vice/src
cart=$src/c64/cart

if grep -q CARTRIDGE_COPRO "$src/cartridge.h"; then
    echo "already applied; copying sources only"
else
    # Cartridge id and name.
    sed -i 's|^#define CARTRIDGE_DEBUGCART          -124 /\* debugcart.c \*/|&\n#define CARTRIDGE_COPRO              -150 /* copro_cart.c */|' "$src/cartridge.h"
    sed -i 's|^#define CARTRIDGE_NAME_DIGIMAX .*|&\n#define CARTRIDGE_NAME_COPRO              "Coprocessor"|' "$src/cartridge.h"

    # Hooks: header, command-line options, resources, shutdown, reset.
    h=$cart/c64carthooks.c
    sed -i 's|^#include "digimax.h"|&\n#include "copro_cart.h"|' "$h"
    sed -i 's#^        || digimax_cmdline_options_init() < 0#&\n        || copro_cmdline_options_init() < 0#' "$h"
    sed -i 's#^        || digimax_resources_init() < 0#&\n        || copro_resources_init() < 0#' "$h"
    sed -i 's#^    digimax_resources_shutdown();#&\n    copro_resources_shutdown();#' "$h"
    sed -i 's#^    if (digimax_cart_enabled()) {#    copro_cart_reset();\n&#' "$h"

    # Build: the core is #included by copro_cart.c, so list it as a header.
    sed -i 's#^\tdigimax.c \\#&\n\tcopro_cart.c \\\n\tcopro_cart.h \\\n\tcopro_core.c \\\n\tcopro_core.h \\#' "$cart/Makefile.am"
fi

# VICE 3.10 bug: with colour logging on and stdout not a terminal, log.c
# passes a NULL string to strlen() and crashes at startup. Always build the
# colourless copy.
sed -i 's#^    if ((log_to_file) || (!log_colorize)) {#    if (1) { /* always: see c64-copro/vice/apply.sh */#' "$src/log.c"

cp "$here/copro_cart.c" "$here/copro_cart.h" "$here/../core/copro_core.c" "$here/../core/copro_core.h" "$cart/"
grep -c copro "$cart/c64carthooks.c" "$cart/Makefile.am" "$src/cartridge.h"
