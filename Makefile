# C64 coprocessor raycaster
#
#   make                 build c64/raycast.prg
#   make run VICE=...    run it in a VICE built with vice/apply.sh

VICE ?= x64sc

all: c64/raycast.prg

c64/tables.inc: c64/gen_tables.py
	python3 $< $@

c64/raycast.prg: c64/raycast.asm c64/tables.inc
	64tass -C -a -B -I c64 -L c64/raycast.lst -o $@ $<

run: c64/raycast.prg
	$(VICE) -copro -autostart $<

clean:
	rm -f c64/raycast.prg c64/raycast.lst c64/tables.inc

.PHONY: all run clean
