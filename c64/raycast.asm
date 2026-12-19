; raycast.asm - C64 side of the coprocessor raycaster (64tass).
;
; The C64 owns the game: map, player, movement, collision, projection and
; drawing. The coprocessor at $DE00 only casts the 40 rays and returns a
; perpendicular distance and wall side for each screen column.
;
; Joystick in port 2: up/down to walk, left/right to turn.
; Build with -D DEMO=1 to replay a scripted walk instead of reading the stick.

COP       = $de00            ; coprocessor registers (see core/copro_core.h)
SCREEN_A  = $0400
SCREEN_B  = $3c00
CHARSET   = $3800
COLRAM    = $d800

CEIL_COL  = 11               ; dark grey
FLOOR_COL = 12               ; grey
LIT_COL   = 14               ; light blue
DARK_COL  = 6                ; blue

TURN      = 3                ; angle units per frame (256 = full turn)
MARGIN    = $50              ; keep 0.31 tiles from walls

posx      = $10              ; 8.8 tiles
posy      = $12
angle     = $14
t         = $15
dx        = $16              ; 16-bit signed step
dy        = $18
nx        = $1a              ; candidate position
probe     = $1c
showing   = $1d              ; 0: screen A on display, 1: screen B
joy       = $1e
mang      = $1f
vec_lit   = $20              ; column routines for the back buffer
vec_dark  = $22
frames    = $24              ; 16-bit count of frames drawn
demo_ptr  = $26              ; DEMO builds: scripted joystick input
demo_left = $28

        .weak
DEMO      = 0
        .endweak

        * = $0801
        .word basic_end, 2026
        .byte $9e
        .text format("%d", start)
        .byte 0
basic_end
        .word 0

start   sei
        lda #0
        sta $d020
        sta $dc02            ; CIA1 port A all inputs: plain joystick reads

        lda COP+$0d          ; coprocessor present?
        cmp #$a5
        beq found
        ldx #0
-       lda msg_nocop,x
        beq *
        sta SCREEN_A,x
        inx
        bne -

found   ldx #8*15-1          ; our 15 characters
-       lda charset_data,x
        sta CHARSET,x
        dex
        bpl -

        ldx #0               ; both screens blank, colour RAM: ceiling on
-       lda #0               ; rows 0-12, floor on rows 13-24
        sta SCREEN_A,x
        sta SCREEN_A+$100,x
        sta SCREEN_A+$200,x
        sta SCREEN_A+$2e8,x
        sta SCREEN_B,x
        sta SCREEN_B+$100,x
        sta SCREEN_B+$200,x
        sta SCREEN_B+$2e8,x
        lda #FLOOR_COL
        sta COLRAM+$200,x
        sta COLRAM+$2e8,x
        lda #CEIL_COL
        sta COLRAM,x
        sta COLRAM+$100,x
        inx
        bne -
        ldx #7
-       sta COLRAM+$200,x    ; cells 512-519 finish row 12
        dex
        bpl -

        lda #CEIL_COL
        sta $d021
        lda #FLOOR_COL
        sta $d022
        lda #LIT_COL
        sta $d023
        lda #DARK_COL
        sta $d024
        lda #$5b             ; extended colour mode, screen on
        sta $d011
        lda #$08
        sta $d016
        lda #$1e             ; screen $0400, characters $3800
        sta $d018

        lda #0               ; send the map
        sta COP+$08
        tax
-       lda map,x
        sta COP+$09
        inx
        bne -

        lda #$80             ; start at (2.5, 2.5) facing east
        sta posx
        sta posy
        lda #2
        sta posx+1
        sta posy+1
        lda #0
        sta angle
        sta showing
        sta frames
        sta frames+1
        sta demo_left
        lda #<demo_script
        sta demo_ptr
        lda #>demo_script
        sta demo_ptr+1
        jsr target_b

mainloop
        jsr input
        lda posx
        sta COP+$00
        lda posx+1
        sta COP+$01
        lda posy
        sta COP+$02
        lda posy+1
        sta COP+$03
        lda angle
        sta COP+$04
        lda #$01             ; cast
        sta COP+$0f
-       bit COP+$0f          ; wait while busy
        bmi -
        jsr draw
        jsr flip
        jmp mainloop

; --------------------------------------------------------------------------
; Drawing: distance -> half wall height via table, then an unrolled column.

draw    ldx #39
column  lda COP+$a8,x        ; distance high byte
        cmp #4
        bcs farcol
        sta t                ; under 4 tiles: index = distance >> 2
        lda COP+$80,x
        lsr t
        ror a
        lsr t
        ror a
        tay
        lda near_tab,y
        jmp gotcol
farcol  cmp #16
        bcc +
        lda far_tab+255      ; 16 tiles or more
        jmp gotcol
+       sta t                ; 4-16 tiles: index = distance >> 4
        lda COP+$80,x
        lsr t
        ror a
        lsr t
        ror a
        lsr t
        ror a
        lsr t
        ror a
        tay
        lda far_tab,y
gotcol  tay                  ; Y = half height, 0-100
        lda COP+$d0,x
        bmi +
        jmp (vec_lit)
+       jmp (vec_dark)
nextcol dex
        bpl column
        rts

drawcol .macro screen, rows
        .for r := 0, r < 25, r += 1
        lda \rows + r*101,y
        sta \screen + r*40,x
        .next
        jmp nextcol
        .endm

draw_lit_a   #drawcol SCREEN_A, rows_lit
draw_dark_a  #drawcol SCREEN_A, rows_dark
draw_lit_b   #drawcol SCREEN_B, rows_lit
draw_dark_b  #drawcol SCREEN_B, rows_dark

; Show the screen just drawn at the bottom of the frame, draw the other next.
flip
-       lda $d012
        cmp #251
        bne -
        inc frames
        bne +
        inc frames+1
+       lda showing
        eor #1
        sta showing
        beq +
        lda #$fe             ; screen $3c00
        sta $d018
        jmp target_a
+       lda #$1e             ; screen $0400
        sta $d018
        jmp target_b

target_a
        lda #<draw_lit_a
        sta vec_lit
        lda #>draw_lit_a
        sta vec_lit+1
        lda #<draw_dark_a
        sta vec_dark
        lda #>draw_dark_a
        sta vec_dark+1
        rts
target_b
        lda #<draw_lit_b
        sta vec_lit
        lda #>draw_lit_b
        sta vec_lit+1
        lda #<draw_dark_b
        sta vec_dark
        lda #>draw_dark_b
        sta vec_dark+1
        rts

; --------------------------------------------------------------------------
; Input, movement and collision: all on the C64.

input
        .if DEMO
        jsr demo_joy
        .else
        lda $dc00
        .fi
        sta joy
        and #$04             ; left
        bne +
        lda angle
        sec
        sbc #TURN
        sta angle
+       lda joy
        and #$08             ; right
        bne +
        lda angle
        clc
        adc #TURN
        sta angle
+       lda joy
        and #$01             ; up: forwards
        bne +
        lda #0
        jsr move
+       lda joy
        and #$02             ; down: backwards
        bne +
        lda #128
        jsr move
+       rts

; A = direction relative to the view angle.
move    clc
        adc angle
        sta mang
        tay
        lda cos_tab,y
        jsr scale
        sta dx
        sty dx+1
        lda mang
        sec
        sbc #64              ; sin(a) = cos(a - 64)
        tay
        lda cos_tab,y
        jsr scale
        sta dy
        sty dy+1

        clc                  ; try X
        lda posx
        adc dx
        sta nx
        lda posx+1
        adc dx+1
        sta nx+1
        jsr probe_x
        sta probe
        lda posy+1
        asl a
        asl a
        asl a
        asl a
        ora probe
        tay
        lda map,y
        bne +
        lda nx
        sta posx
        lda nx+1
        sta posx+1
+
        clc                  ; try Y
        lda posy
        adc dy
        sta nx
        lda posy+1
        adc dy+1
        sta nx+1
        lda dy+1
        sta dx+1             ; probe_x reads the sign from dx+1
        jsr probe_x
        asl a
        asl a
        asl a
        asl a
        ora posx+1
        tay
        lda map,y
        bne +
        lda nx
        sta posy
        lda nx+1
        sta posy+1
+       rts

; Tile coordinate MARGIN ahead of nx in the direction of travel.
probe_x lda dx+1
        bmi +
        clc
        lda nx
        adc #MARGIN
        lda nx+1
        adc #0
        rts
+       sec
        lda nx
        sbc #MARGIN
        lda nx+1
        sbc #0
        rts

; Scripted input: pairs of (joystick byte, frames), ended by a 0 count.
; demo_ptr points at the current step, demo_left counts its frames down.
demo_joy
        lda demo_left
        bne +
        ldy #1
        lda (demo_ptr),y
        beq demo_end
        sta demo_left
+       dec demo_left
        ldy #0
        lda (demo_ptr),y
        pha
        lda demo_left
        bne +
        lda demo_ptr         ; step done: move to the next one
        clc
        adc #2
        sta demo_ptr
        bcc +
        inc demo_ptr+1
+       pla
        rts
demo_end
        lda #$ff             ; script over: no input
        rts

UP    = $fe
DOWN  = $fd
LEFT  = $fb
RIGHT = $f7
NONE  = $ff
demo_script                  ; east, south, west, through the door, look round
        .byte UP, 68, RIGHT, 21, UP, 51, RIGHT, 21, UP, 51
        .byte LEFT, 21, UP, 45, LEFT, 21, NONE, 25, RIGHT, 60, UP, 40
        .byte NONE, 1, 0, 0

; Signed byte in A -> A = value >> 3 (arithmetic), Y = sign extension.
scale   ldy #0
        cmp #$80
        bcc +
        dey
+       cmp #$80
        ror a
        cmp #$80
        ror a
        cmp #$80
        ror a
        rts

; --------------------------------------------------------------------------

        .enc "screen"
msg_nocop
        .text "no coprocessor at $de00", 0
        .enc "none"

; 16 x 16 map: 0 empty, anything else a wall.
map     .byte 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,2,2,0,0,0,0,0,0,3,0,3,0,1
        .byte 1,0,0,2,2,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,3,0,3,0,1
        .byte 1,1,1,0,1,1,1,1,1,1,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,1,1,0,1,1,1
        .byte 1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1
        .byte 1,0,0,4,0,0,4,0,0,1,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,0,2,2,2,0,1
        .byte 1,0,0,4,0,0,4,0,0,1,0,2,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,0,2,0,2,0,1
        .byte 1,1,1,0,1,1,1,1,0,1,0,0,0,2,0,1
        .byte 1,0,0,0,0,0,0,1,0,0,0,0,0,0,0,1
        .byte 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1

        .include "tables.inc"

        .cerror * > CHARSET, "program overlaps the character set"
