# C64 coprocessor raycaster
#
#   make                 build c64/raycast.prg
#   make run VICE=...    run it in a VICE built with vice/apply.sh
#   make schematic       docs/hardware/schematic.svg and netlist.md

VICE ?= x64sc

all: c64/raycast.prg

GEN = c64/tables.inc c64/textures.inc c64/rowt_lo.inc c64/rowt_47.inc c64/high.inc c64/gun.inc c64/sound.inc

$(GEN) &: c64/gen_tables.py
	python3 $< c64/tables.inc

c64/raycast.prg: c64/raycast.asm c64/sound.asm c64/particles.asm $(GEN)
	64tass -C -a -B -I c64 -L c64/raycast.lst -o $@ $<

run: c64/raycast.prg
	$(VICE) -copro -autostart $<

clean:
	rm -f c64/*.prg c64/*.lst $(GEN)

.PHONY: all run clean

test:
	cc -O1 -Wall -Wextra -o tests/test_core tests/test_core.c core/copro_core.c -lm
	tests/test_core

.PHONY: test

schematic:
	python3 tools/gen_schematic.py docs/hardware

.PHONY: schematic
