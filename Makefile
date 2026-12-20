# C64 coprocessor raycaster
#
#   make                 build c64/raycast.prg
#   make run VICE=...    run it in a VICE built with vice/apply.sh
#   make schematic       docs/hardware/schematic.svg and netlist.md
#   make kicad           KiCad schematic and board in docs/hardware/kicad
#   make route           autoroute the board with Freerouting (FREEROUTING=path/to.jar)
#   make fab             Gerbers and drill files, zipped for a PCB maker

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

KICAD_PYTHON ?= /Applications/KiCad/KiCad.app/Contents/Frameworks/Python.framework/Versions/Current/bin/python3
FREEROUTING ?= freerouting.jar
KICAD_DIR = docs/hardware/kicad

kicad:
	python3 tools/gen_kicad.py $(KICAD_DIR)
	$(KICAD_PYTHON) tools/kicad_board.py $(KICAD_DIR)

route: kicad
	java -jar $(FREEROUTING) -de $(KICAD_DIR)/c64-copro.dsn -do $(KICAD_DIR)/c64-copro.ses -mp 80 --gui.enabled=false
	$(KICAD_PYTHON) tools/kicad_board.py $(KICAD_DIR)

fab:
	rm -rf $(KICAD_DIR)/fab
	mkdir -p $(KICAD_DIR)/fab
	kicad-cli pcb drc --exit-code-violations --severity-error -o $(KICAD_DIR)/fab/drc.rpt $(KICAD_DIR)/c64-copro.kicad_pcb
	kicad-cli pcb export gerbers --layers F.Cu,B.Cu,F.SilkS,B.SilkS,F.Mask,B.Mask,Edge.Cuts -o $(KICAD_DIR)/fab/ $(KICAD_DIR)/c64-copro.kicad_pcb
	kicad-cli pcb export drill -o $(KICAD_DIR)/fab/ $(KICAD_DIR)/c64-copro.kicad_pcb
	rm -f $(KICAD_DIR)/c64-copro-gerbers.zip
	cd $(KICAD_DIR)/fab && zip -q ../c64-copro-gerbers.zip *.g* *.drl

.PHONY: kicad route fab
