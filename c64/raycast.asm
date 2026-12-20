; raycast.asm - C64 side of the coprocessor raycaster (64tass).
;
; The C64 owns the game: map, player, doors, enemies, movement, collision,
; AI, projection and drawing. The coprocessor at $DE00 casts the rays,
; transforms the objects into screen space and checks line of sight.
;
; Joystick in port 2: up/down to walk, left/right to turn, fire to open a
; door in front of you or to shoot.
; Build with -D DEMO=1 to replay a scripted walk instead of reading the stick.
;
; Display: multicolour bitmap, double-buffered in two VIC banks. The 3D view
; is 40 columns x 96 row pairs (160 x 192 pixels); textures are 32 x 32.
;
; Memory (KERNAL and BASIC switched out):
;   $0801-$27ff  code and small tables, $2800 textures
;   $4000 screen A, $4400 sprites A, $4640 column code, $6000 bitmap A,
;   $7f40 texel rows for row pair 47
;   $8000 screen B, $8400 sprites B, $a000 bitmap B
;   $c000 texel rows 0-31
;   $e000 flipped textures, $f800 texel rows 32-46 (loaded at $a000, moved)

COP       = $de00            ; coprocessor registers (see core/copro_core.h)
COP2      = $df00            ; more results in I/O2 (protocol 3)
SCREEN_A  = $4000
SCREEN_B  = $8000
BITMAP_A  = $6000
BITMAP_B  = $a000
SPRITES_A = $4400
SPRITES_B = $8400
SPR_PTR0  = (SPRITES_A & $3fff) / 64
CODE_COLS = $4640
TEXTURES  = $2800            ; below the code's limit; 6 KB
FLIPPED   = $e000            ; the same textures upside down
FLIP_PAGES = (FLIPPED - TEXTURES) >> 8
ROWT_LO   = $c000            ; row pairs 0-31, 128 bytes each
ROWT_HI   = $f800            ; row pairs 32-46
HIGH_STASH = $a000           ; where $e000-$ff7f loads
ROWT_47   = $7f40
COLRAM    = $d800

FOG_FAR   = 8                ; tiles: anything further is fogged the most
CEIL_COL  = 11               ; dark grey
FLOOR_COL = 12               ; grey
FOG_COL   = 11               ; dark grey: the floor's far rows
ROWPAIRS  = 96
HORIZON   = 48               ; first row pair below the horizon
HALF      = 48               ; row pairs above (and below) the horizon
UNIT      = 22               ; bytes of column code per pair of row pairs
MAXTICKS  = 6                ; game steps caught up per drawn frame, at most
BAR_LINE  = 51 + 192         ; raster line where the status bar starts
TOP_LINE  = 16               ; raster line where sprites come back on
MAXVIS    = 3                ; cyborgs drawn at once: two sprites each
                             ; (sprites 2-7; 0 and 1 are the gun)
NSLOTS    = 7                ; sprite slots: 0 blank, 1-6 the cyborgs' images
SOUND_CODE = $9000           ; sound driver and music
GUN_A     = $5800            ; gun frames in bank 1, copied to bank 2
GUN_B     = $8800            ; ($9000-$9fff shows the character ROM to the VIC)
GUN_PTR_A = (GUN_A & $3fff) / 64
GUN_PTR_B = (GUN_B & $3fff) / 64
GUN_Y     = BAR_LINE - 42 - 4 ; gun sits on the status bar, bobbing down
                             ; at most 3 lines (the bar interrupt is late)
GUN_TICKS = 10               ; firing animation: 3 ticks flash, then recoil

TURN      = 3                ; angle units per tick (256 = full turn)
MARGIN    = $50              ; player keeps 0.31 tiles from walls
OMARGIN   = $40              ; enemies keep 0.25 tiles
NOBJ      = 6                ; enemies
NVOBJ     = 8                ; objects shown: the enemies, then the two
                             ; nearest pickups
NITEMS    = 8                ; pickups placed in the map
SH_MEDKIT = 3                ; shapes the coprocessor draws (after poses 0-2)
SH_AMMO   = 4
SH_DIE    = 5                ; 5-8: dying (recoil, buckle, slump, wreck)
DIE_TICKS = 30               ; ticks from the kill to the explosion
MEDKIT_HP = 25
CRATE_AMMO = 10
EXIT_TILE = 5
NDOORS    = 16
ESPEED    = 4                ; enemy step per axis per tick (1/256 tiles)
DETOUR    = 40               ; ticks an enemy keeps going round an obstacle
DOOR_STEP = 6                ; door opens in about 0.85 s (Wolf3D: 0.9 s)
DOOR_HOLD = 214              ; ticks a door stays open (Wolf3D: 300 tics, 4.3 s)
FIRE      = $10

ST_DEAD   = 0                ; enemy states
ST_IDLE   = 1
ST_CHASE  = 2
ST_DYING  = 3
ST_DROP   = 4                ; destroyed, left an ammo drop
ST_ITEM   = 5                ; objects 6-7: a pickup from the map

D_CLOSED  = 0                ; door states
D_OPENING = 1
D_OPEN    = 2
D_CLOSING = 3

G_PLAY    = 0                ; game states
G_DEAD    = 1
G_CLEAR   = 2

START_HP  = 100
START_AMMO = 30
KILL_AMMO = 4                ; ammo in the drop each cyborg leaves

posx      = $10              ; 8.8 tiles
posy      = $12
angle     = $14
t         = $15
dx        = $16              ; 16-bit signed step
dy        = $18
nx        = $1a              ; candidate position
probe     = $1c
back      = $1d              ; buffer being drawn: 0 = A, 1 = B
joy       = $1e
mang      = $1f
h2        = $20              ; column: half wall height in row pairs (0-127)
tcol      = $21              ; column: texture column (32 bytes)
tcolf     = $4b              ; and the same column, flipped
src       = $4d              ; HUD: glyph source
dsta      = $4f              ; and its cell in bitmaps A and B
dstb      = $51
seed      = $53              ; random numbers
health    = $54
ammo      = $55
cyborgs    = $56              ; enemies left
gstate    = $57              ; G_PLAY, G_DEAD or G_CLEAR
hud_dirty = $58
cur_en    = $59              ; sprites shown this frame (off over the bar)
irq_a2    = $5a
irq_x2    = $5b
sp        = $5c              ; sprite slot being filled
cbase     = $23              ; column code for this buffer and screen half
jv        = $25              ; entry into the column code
pp        = $27              ; exit: where the rts goes
demo_ptr  = $2a              ; DEMO builds: scripted joystick input
demo_left = $2c
oldjoy    = $2d
flash     = $2e              ; ticks left of the shot flash
t2        = $2f
idx       = $30
stp       = $31              ; 16-bit enemy step
cx        = $33
cy        = $34
nvis      = $35              ; objects on screen this frame
save_x    = $36
k         = $37
dlo       = $38
dhi       = $39
ticks     = $3a              ; 50 Hz, counted by the raster interrupt
done      = $3b              ; ticks the game has caught up with
flip_req  = $3c              ; set: show buffer 'back' at the next interrupt,
                             ; which then makes the other one the back
col       = $3d
bcol      = $3e              ; col + 40 * back: per-buffer column state
sfrom     = $3f
sto       = $40
saveop    = $41
hc        = $42              ; half height on screen, 0-48
frames    = $45              ; 16-bit count of frames drawn
irq_a     = $47
irq_x     = $48
irq_y     = $49
steps     = $4a

        .weak
DEMO      = 0
        .endweak

; Address of the texel-row table for row pair r (0-47).
rowt    .function r
        .endf r < 32 ? ROWT_LO + r * 128 : (r < 47 ? ROWT_HI + (r - 32) * 128 : ROWT_47)

; --------------------------------------------------------------------------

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

        lda COP+$0d          ; coprocessor present, protocol 3 or later?
        cmp #$a5
        bne nocop
        lda COP+$0e
        cmp #7
        bcs found
nocop   ldx #0
-       lda msg_nocop,x
        beq *
        sta $0400,x
        inx
        bne -

found   lda #$7f             ; no CIA interrupts
        sta $dc0d
        sta $dd0d
        lda $dc0d
        lda $dd0d
        lda #$35             ; RAM everywhere but I/O
        sta $01

        ldx #0               ; flipped textures and texel rows 32-46 up to
        ldy #32              ; $e000 (32 pages; the vectors are set after)
mv_src  lda HIGH_STASH,x
mv_dst  sta FLIPPED,x
        inx
        bne mv_src
        inc mv_src + 2
        inc mv_dst + 2
        dey
        bne mv_src

        ldx #0               ; gun frames into bank 2 as well
-       lda GUN_A,x
        sta GUN_B,x
        lda GUN_A+$80,x
        sta GUN_B+$80,x
        lda GUN_A+$100,x     ; 6 frames: 384 bytes
        sta GUN_B+$100,x
        inx
        bpl -

        ldx #0               ; sprite slots empty in both banks: the
        lda #0               ; coprocessor's images are copied in per frame
-       .for p := 0, p < NSLOTS * 64, p += $100
        .if p + $100 > NSLOTS * 64   ; last part: stop at the column code
        cpx #<(NSLOTS * 64)
        bcs +
        .endif
        sta SPRITES_A+p,x
        sta SPRITES_B+p,x
        .next
+       inx
        bne -

        lda #$a7             ; random seed (never 0)
        sta seed

; A new game starts here, also after "fire to restart".
new_game
        ldx #0               ; both bitmaps all ceiling/floor ($ff), both
-       lda #$ff             ; screens all black, colour RAM: ceiling on rows
        .for p := 0, p < $1f00, p += $100
        sta BITMAP_A+p,x
        sta BITMAP_B+p,x
        .next
        lda #0
        sta SCREEN_A,x
        sta SCREEN_A+$100,x
        sta SCREEN_A+$200,x
        sta SCREEN_A+$2e8,x
        sta SCREEN_B,x
        sta SCREEN_B+$100,x
        sta SCREEN_B+$200,x
        sta SCREEN_B+$2e8,x
        inx
        bne -
        lda #<COLRAM         ; colour RAM: ceiling and floor, a colour per row
        sta fxp
        lda #>COLRAM
        sta fxp+1
        ldx #0
-       lda row_col,x
        ldy #39
-       sta (fxp),y
        dey
        bpl -
        lda fxp
        clc
        adc #40
        sta fxp
        bcc +
        inc fxp+1
+       inx
        cpx #24
        bne --
        ldx #0
        lda #$ff
-       sta BITMAP_A+$1f00,x
        sta BITMAP_B+$1f00,x
        inx
        cpx #$40
        bne -
        ldx #79              ; nothing drawn yet in either buffer
-       lda #0
        sta old_hc,x
        sta old_col,x
        lda #$ff             ; no tile byte is $ff
        sta old_tile,x
        dex
        bpl -
        ldx #$c0             ; row 24 of the colour RAM stays black
        lda #0
-       sta COLRAM+$3c0-$c0,x
        inx
        bne -

        lda #<irq
        sta $fffe
        lda #>irq
        sta $ffff
        lda #<nmi
        sta $fffa
        lda #>nmi
        sta $fffb

        lda #0
        sta $d021
        sta $d015            ; sprites off until the first frame
        sta $d01b            ; sprites in front of the walls
        sta cur_en
        lda #$ff             ; multicolour sprites: armour light grey,
        sta $d01c            ; details black, accent per sprite
        lda #15
        sta $d025
        lda #0
        sta $d026
        lda #$3b             ; bitmap mode, screen on, raster bit 8 clear
        sta $d011
        lda #$18             ; multicolour
        sta $d016
        lda #$08             ; screen at +$0000, bitmap at +$2000
        sta $d018
        lda $dd00            ; show bank A ($4000)
        and #$fc
        ora #2
        sta $dd00
        lda #BAR_LINE        ; raster interrupt where the status bar starts
        sta $d012
        lda #1
        sta $d01a
        sta $d019

        lda #0               ; send the map and find the doors
        sta COP+$08
        tax
-       lda map,x
        sta COP+$09
        cmp #$40
        bcc +
        cmp #$60
        bcs +
        and #$0f
        tay
        txa
        sta door_tile,y
+       inx
        bne -

        ldx #NDOORS-1
        lda #0
-       sta door_open,x
        sta door_state,x
        dex
        bpl -

        ldx #NOBJ-1          ; enemies start idle at their spawn points
-       lda spawn_xl,x
        sta obj_xl,x
        lda spawn_xh,x
        sta obj_xh,x
        lda spawn_yl,x
        sta obj_yl,x
        lda spawn_yh,x
        sta obj_yh,x
        lda #ST_IDLE
        sta obj_state,x
        txa                  ; odd and even enemies go round opposite ways
        ror a
        ror a
        and #$80
        sta obj_side,x
        lda #0
        sta obj_detour,x
        sta obj_atk,x
        sta obj_fire,x
        sta obj_walk,x
        dex
        bpl -
        lda #0               ; no pickups shown yet, all in place
        sta obj_state+NOBJ
        sta obj_state+NOBJ+1
        sta fx_nsave         ; no bolts, nothing plotted
        sta fx_nsave+1
        sta fx_ncol
        sta fx_ncol+1
        ldx #NBOLT-1
-       sta bolt_life,x
        dex
        bpl -
        ldx #NITEMS-1
        lda #1
-       sta item_live,x
        dex
        bpl -

        lda #$80             ; player at (2.5, 2.5) facing east
        sta posx
        sta posy
        lda #2
        sta posx+1
        sta posy+1
        lda #0
        sta angle
        sta frames
        sta frames+1
        sta demo_left
        sta nvis
        sta flash
        sta light_req
        sta gun_anim
        sta sh_en
        sta ticks
        sta flip_req
        lda #1               ; A is on display: draw into B first
        sta back
        lda #$ff
        sta done             ; one game step before the first frame
        sta oldjoy
        lda #<demo_script
        sta demo_ptr
        lda #>demo_script
        sta demo_ptr+1
        lda #START_HP
        sta health
        lda #START_AMMO
        sta ammo
        lda #NOBJ
        sta cyborgs
        lda #G_PLAY
        sta gstate
        lda #1
        sta hud_dirty
        jsr sound_init       ; the music starts with each game
        cli

; The game runs at 50 steps a second whatever the frame rate: before each
; frame it catches up with the ticks counted by the raster interrupt.
mainloop
        lda ticks
        sec
        sbc done
        beq mainloop         ; drawing faster than 50 Hz: wait for a tick
frame_start
        cmp #MAXTICKS+1
        bcc +
        lda #MAXTICKS
+       sta steps
        sta fx_dt            ; particle time for this frame
        lda ticks
        sta done
st_loop lda gstate
        bne +
        jsr input
        jsr pickups
        jsr bolts_update
        jmp st_logic
+       jsr restart_check    ; game over: wait for fire
st_logic
        jsr doors_update
        jsr enemies_update
        dec steps
        bne st_loop
steps_done
        lda light_req        ; muzzle flash: this frame and the next, fading
        sta lit
        beq +
        dec light_req
+
        lda hud_dirty
        beq +
        jsr hud_update
+       jsr send
        lda #$01             ; cast and transform
        sta COP+$0f
-       bit COP+$0f          ; wait while busy
        bmi -
-       lda flip_req         ; last frame still waiting to be shown?
        bne -
        jsr fx_restore       ; last particles in this buffer: gone
        jsr draw
draw_done
        ldy lit              ; cyborgs and pickups lit by the flash too
        lda armour_col,y
        sta sh_armour
        jsr fx_plot          ; this frame's particles and bolts
        jsr sprites
frame_done
        lda #1               ; show it at the bottom of the screen; the game
        sta flip_req         ; and the next cast go on meanwhile
        inc frames
        bne +
        inc frames+1
+       jmp mainloop

; Everything the coprocessor needs for this frame.
send    lda posx
        sta COP+$00
        lda posx+1
        sta COP+$01
        lda posy
        sta COP+$02
        lda posy+1
        sta COP+$03
        lda angle
        sta COP+$04
        ldx #NDOORS-1
-       lda door_open,x
        sta COP+$10,x
        dex
        bpl -
        jsr pick_items
        lda #NVOBJ
        sta COP+$06
        ldx #NVOBJ-1
-       txa
        asl a
        asl a
        tay
        lda obj_xl,x
        sta COP+$20,y
        lda obj_xh,x
        sta COP+$21,y
        lda obj_yl,x
        sta COP+$22,y
        lda obj_yh,x
        sta COP+$23,y
        cpx #NOBJ            ; pickups: their shape is set already
        bcs ++
        lda #SH_AMMO         ; a drop
        ldy obj_state,x
        cpy #ST_DROP
        beq +
        cpy #ST_DYING
        bne sd_walk
        ldy obj_timer,x      ; dying: the frame from the time left
        lda die_pose,y
        jmp +
sd_walk lda obj_walk,x       ; pose: stand, left leg up, stand, right leg up
        lsr a
        lsr a
        lsr a
        and #3
        tay
        lda walk_pose,y
+       sta obj_shape,x
+       lda obj_shape,x
        sta COP2+$28,x
        dex
        bpl -
        jmp send_fx          ; bolts and particle time

; --------------------------------------------------------------------------
; Raster interrupt where the status bar starts: hide the sprites under it,
; count a tick, and if a frame is ready show it and move the sprites at the
; same moment. A second one near the top turns the sprites back on.

irq     sta irq_a
        stx irq_x
        sty irq_y
        ldx #7               ; a sprite the VIC has started keeps going even
        lda #SPR_PTR0        ; if disabled, so point them all at the blank
-       sta SCREEN_A+$3f8,x  ; frame (pointers are read every line)
        sta SCREEN_B+$3f8,x
        dex
        bpl -
        inc ticks
        jsr sound_tick
        lda flip_req
        beq irq_flash
        lda $dd00            ; bank: A = %10, B = %01
        and #$fc
        ldx back
        ora bank_bits,x
        sta $dd00
        jsr fx_flip          ; particles' colour RAM, in step with the bank
        ldx #7
-       lda sh_ptr,x
        sta cur_ptr,x
        txa
        asl a
        tay
        lda sh_x,x
        sta $d000,y
        lda sh_y,x
        sta $d001,y
        lda sh_col,x
        sta $d027,x
        dex
        bpl -
        lda sh_msb
        sta $d010
        lda sh_xexp
        sta $d01d
        lda sh_yexp
        sta $d017
        lda sh_en
        sta cur_en
        lda sh_armour
        sta $d025
        lda back
        eor #1
        sta back
        lda #0
        sta flip_req
irq_flash
        lda flash            ; muzzle flash in the border
        beq +
        dec flash
        bne +
        lda #0
        sta $d020
+       lda #<irq_top
        sta $fffe
        lda #>irq_top
        sta $ffff
        lda #TOP_LINE
        sta $d012
        lda #$ff
        sta $d019
        lda irq_a
        ldx irq_x
        ldy irq_y
nmi     rti

irq_top sta irq_a2
        stx irq_x2
        ldx #7               ; sprites back on for the 3D view
-       lda cur_ptr,x
        sta SCREEN_A+$3f8,x
        sta SCREEN_B+$3f8,x
        dex
        bpl -
        lda cur_en
        sta $d015
        ldx irq_x2
        lda #<irq
        sta $fffe
        lda #>irq
        sta $ffff
        lda #BAR_LINE
        sta $d012
        lda #$ff
        sta $d019
        lda irq_a2
        rti

bank_bits .byte 2, 1

; --------------------------------------------------------------------------
; Walls. For each column: distance -> half height (table), tile -> texture
; and colours (tables), texture coordinate -> texture column. A column the
; coprocessor reports exactly as this buffer last showed it is skipped.
; Otherwise the wall is drawn outwards from the horizon, and rows that were
; wall in this buffer last time and are now ceiling or floor are cleared.

draw    ldy back             ; a different muzzle light from this buffer's
        ldx #0               ; last frame: every column's colours to check
        lda lit
        cmp last_lit,y
        beq +
        sta last_lit,y
        inx
+       stx relit
        ldx #39
dr_col  stx col
        txa
        ldy back
        beq +
        clc
        adc #40
+       tay
        sty bcol
        lda COP+$80,x        ; same as last time in this buffer?
        cmp old_dlo,y
        bne dr_new
        lda COP+$a8,x
        cmp old_dhi,y
        bne dr_new
        lda COP+$d0,x
        cmp old_tile,y
        bne dr_new
        lda COP2,x
        cmp old_tex,y
        bne dr_new
        lda relit            ; same wall: only the light can have changed
        beq +
        jsr light_column
+       jmp dc_next
dr_new  jsr light_column
        lda COP+$80,x
        sta old_dlo,y
        lda COP+$a8,x
        sta old_dhi,y
        sta t
        lda COP2,x
        sta old_tex,y
        lda COP+$d0,x
        sta old_tile,y
        lda COP+$80,x        ; distance -> h2
        jsr h2_of
        sta h2
        cmp #HALF+1
        bcc +
        lda #HALF
+       sta hc

        ldy COP+$d0,x        ; texture column, and its flipped twin
        lda tex_page,y
        sta t
        lda COP2,x           ; u | next << 5
        and #63
        tay
        lda slot_lo,y
        sta tcol
        sta tcolf
        lda slot_hi,y
        clc
        adc t
        sta tcol+1
        adc #FLIP_PAGES
        sta tcolf+1

        lda back             ; column code for this buffer and screen half
        asl a
        cpx #20
        bcc +
        ora #1
+       tay
        lda code_lo,y
        sta cbase
        lda code_hi,y
        sta cbase+1
        lda colx8,x
        tax                  ; X = byte offset of the column in its half

        lda #0               ; wall: pairs 0 .. hc-1 out from the horizon
        sta sfrom
        lda hc
        sta sto
        jsr span
        ldy bcol             ; it was taller: back to ceiling and floor
        lda hc
        cmp old_hc,y
        bcs +
        sta sfrom
        lda old_hc,y
        sta sto
        lda #<ff_column
        sta tcol
        sta tcolf
        lda #>ff_column
        sta tcol+1
        sta tcolf+1
        jsr span
        ldy bcol
+       lda hc
        sta old_hc,y

dc_next ldx col
        dex
        bmi +
        jmp dr_col
+       rts

; Run the column code from pair sfrom up to (not including) sto, by
; putting an rts at sto for the call. X = column offset, kept.
span    lda sfrom
        cmp sto
        bcs sp_none
        ldy sto
        lda cbase
        clc
        adc mul_lo,y
        sta pp
        lda cbase+1
        adc mul_hi,y
        sta pp+1
        ldy #0
        lda (pp),y
        sta saveop
        lda #$60             ; rts
        sta (pp),y
        ldy sfrom
        lda cbase
        clc
        adc mul_lo,y
        sta jv
        lda cbase+1
        adc mul_hi,y
        sta jv+1
        jsr sp_go
        ldy #0
        lda saveop
        sta (pp),y
sp_none rts
sp_go   jmp (jv)

; A = colours (main << 4 | shade) for the 24 cells of column col.
; X = column, bcol = its index for this buffer: set its screen RAM
; colours from the tile, the side, the fog by distance and the muzzle light.
; Returns X = column, Y = bcol.
light_column
        ldy COP+$a8,x        ; fog by distance, less the muzzle flash
        cpy #FOG_FAR
        bcc +
        ldy #FOG_FAR
+       lda fog_of,y
        sec
        sbc lit
        bcs +
        lda #0
+       ldy COP+$d0,x        ; tile | side
        ora style_of,y
        tay
        lda fog_col,y
        ldy bcol
        cmp old_col,y
        beq +
        sta old_col,y
        jsr colour_column
        ldx col
        ldy bcol
+       rts

colour_column
        ldx col
        ldy back
        bne +
        .for r := 0, r < 24, r += 1
        sta SCREEN_A + r*40,x
        .next
        rts
+
        .for r := 0, r < 24, r += 1
        sta SCREEN_B + r*40,x
        .next
        rts

; Distance (A = low byte, t = high byte, 8.8 tiles) -> A = h2.
; Under 4 tiles in 1/64-tile steps, then 1/16-tile steps up to 16 tiles.
halfh_of
h2_of   ldy t
        cpy #4
        bcs +
        lsr t
        ror a
        lsr t
        ror a
        tay
        lda near_tab,y
        rts
+       cpy #16
        bcc +
        lda far_tab+255
        rts
+       lsr t
        ror a
        lsr t
        ror a
        lsr t
        ror a
        lsr t
        ror a
        tay
        lda far_tab,y
        rts

code_lo .byte <col_a_l, <col_a_r, <col_b_l, <col_b_r
code_hi .byte >col_a_l, >col_a_r, >col_b_l, >col_b_r
colx8   .for c := 0, c < 40, c += 1
        .byte (c % 20) * 8
        .next
mul_lo  .for i := 0, i <= HALF, i += 1
        .byte <(i * UNIT)
        .next
mul_hi  .for i := 0, i <= HALF, i += 1
        .byte >(i * UNIT)
        .next

; --------------------------------------------------------------------------
; Objects -> hardware sprites. The coprocessor gave screen X, depth and
; flags; the C64 hides what is behind a nearer wall, sizes the rest from
; the same height table as the walls, sorts them nearest first (sprite 0
; is drawn in front) and fills the shadow registers that flip applies.

sprites lda #0
        sta nvis
        ldx #0
spr_obj lda obj_state,x
        beq spr_next
        lda COP+$60,x        ; in front of the camera?
        bpl spr_next
        lda COP+$58,x        ; depth under 16 tiles?
        cmp #16
        bcs spr_next
        sta dhi
        lda COP+$50,x
        sta dlo
        lda COP2+$60,x       ; an image to show? (the coprocessor has already
        bpl spr_next         ; cleared what is behind walls)
        lda dhi
        sta t
        lda dlo
        jsr halfh_of
        sta t2               ; h2, for the hit test
        ldy nvis
        lda t2
        sta vis_h,y
        lda dlo
        sta vis_dlo,y
        lda dhi
        sta vis_dhi,y
        lda COP+$40,x
        sta vis_sxlo,y
        lda COP+$48,x
        sta vis_sxhi,y
        txa
        sta vis_obj,y
        inc nvis
spr_next
        inx
        cpx #NVOBJ
        bne spr_obj
spr_sort                     ; insertion sort of ord[] by depth, nearest first
        ldx #0
-       cpx nvis
        beq +
        txa
        sta ord,x
        inx
        bne -
+       lda #1
        sta k
srt_i   lda k
        cmp nvis
        bcs srt_done
        tax
srt_j   cpx #0
        beq srt_inc
        ldy ord-1,x          ; previous entry's depth
        lda vis_dlo,y
        sta dlo
        lda vis_dhi,y
        sta dhi
        ldy ord,x            ; current nearer than previous?
        lda vis_dlo,y
        cmp dlo
        lda vis_dhi,y
        sbc dhi
        bcs srt_inc
        lda ord-1,x          ; swap and keep going down
        sta ord,x
        tya
        sta ord-1,x
        dex
        jmp srt_j
srt_inc inc k
        jmp srt_i
srt_done

        ; cyborg k (nearest first) <- vis entry ord[k]: sprite 2k is its
        ; top half, 2k+1 its bottom half. The coprocessor gave the position
        ; and the image; the C64 picks the four nearest, sets the registers
        ; and copies the images into this buffer's sprite slots.
        lda #0
        sta sh_en
        sta sh_msb
        sta sh_xexp
        sta sh_yexp
        jsr gun_sprites
        ldx #0
spr_assign
        cpx nvis
        beq +
        cpx #MAXVIS
        bne ++
+       rts
+       stx k
        lda pair_tab,x
        sta dlo              ; this pair's bits in the sprite registers
        lda img_lo,x         ; its sprite slots in the back buffer
        sta sp
        lda img_hi,x
        ldy back
        beq +
        clc
        adc #>(SPRITES_B - SPRITES_A)
+       sta sp+1
        ldy ord,x
        lda vis_obj,y
        sta idx              ; object
        tay
        txa
        asl a
        adc #2
        tax                  ; X = top sprite (2k + 2)
        lda COP2+$50,y
        sta sh_x,x
        sta sh_x+1,x
        lda COP2+$58,y
        beq +
        lda sh_msb
        ora dlo
        sta sh_msb
+       lda COP2+$60,y
        lsr a
        bcc +
        lda sh_xexp
        ora dlo
        sta sh_xexp
        lda sh_yexp
        ora dlo
        sta sh_yexp
+       lda COP2+$40,y
        sta sh_y,x
        lda COP2+$48,y
        sta sh_y+1,x
        txa
        clc
        adc #SPR_PTR0-1      ; slots 2k + 1, 2k + 2
        sta sh_ptr,x
        adc #1
        sta sh_ptr+1,x
        tya                  ; the image: 63 bytes per sprite
        sta COP2+$30
        ldy #0
-       lda COP2+$31
        sta (sp),y
        iny
        cpy #63
        bne -
        ldy #64
-       lda COP2+$31
        sta (sp),y
        iny
        cpy #127
        bne -
        ldy idx              ; pickups: colour by shape
        lda obj_shape,y
        cmp #SH_MEDKIT
        bcc +
        cmp #SH_DIE
        bcs +
        tay
        lda shape_col-SH_MEDKIT,y
        jmp sc_set
+       lda obj_state,y      ; cyborgs: colour from the state
        cmp #ST_DYING
        bne sc_live
        lda obj_timer,y
        and #7
        tay
        lda dying_col,y
        jmp sc_set
sc_live pha
        lda obj_fire,y       ; firing: yellow
        beq sc_state
        pla
        lda #7
        jmp sc_set
sc_state
        pla
        tay
        lda state_col,y
sc_set  sta sh_col,x
        sta sh_col+1,x
        lda sh_en
        ora dlo
        sta sh_en
        ldx k
        inx
        jmp spr_assign

;
; The player's gun (a twin-rail blaster): sprites 0 and 1 side by side, Y-expanded, in front of
; the cyborgs. It bobs while you walk and kicks when you fire.
gun_sprites
        lda gstate
        cmp #G_DEAD
        bne +
        rts                  ; destroyed: no gun
+       ldy #0               ; frame 0: idle
        lda gun_anim
        beq gs_frame
        ldy #2               ; frame 1: firing
        cmp #GUN_TICKS-2
        bcs gs_frame
        ldy #4               ; frame 2: recoil
gs_frame
        tya
        clc
        adc #GUN_PTR_A
        ldx back             ; the frames' address differs between the banks
        beq +
        adc #(GUN_PTR_B - GUN_PTR_A) & $ff
+       sta sh_ptr
        clc
        adc #1
        sta sh_ptr+1
        ldx #14              ; energy cells light blue, yellow while firing
        cpy #2
        bne +
        ldx #7
+       stx sh_col
        stx sh_col+1
        lda gun_step         ; bob with the walk
        lsr a
        and #15
        tax
        lda gun_bob_x,x
        clc
        adc #24 + 160 - 24
        sta sh_x
        clc
        adc #24
        sta sh_x+1
        lda gun_bob_y,x
        clc
        adc #GUN_Y
        sta sh_y
        sta sh_y+1
        lda sh_en
        ora #3
        sta sh_en
        lda sh_yexp
        ora #3
        sta sh_yexp
        rts

gun_bob_x .char 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1
gun_bob_y .byte 0, 1, 2, 3, 3, 3, 2, 1, 0, 1, 2, 3, 3, 3, 2, 1

;
; Objects 6 and 7 show the two pickups nearest the player (tiles apart on
; X plus on Y), so the eight the coprocessor draws are enough.
pick_items
        lda #$ff
        sta best_d
        sta best_d+1
        sta best_i
        sta best_i+1
        ldx #NITEMS-1
pi_loop lda item_live,x
        beq pi_next
        lda item_x,x
        sec
        sbc posx+1
        bcs +
        eor #$ff
        adc #1
+       sta t
        lda item_y,x
        sec
        sbc posy+1
        bcs +
        eor #$ff
        adc #1
+       clc
        adc t
        cmp best_d
        bcs pi_2nd
        ldy best_d           ; nearest so far: the old nearest is second
        sty best_d+1
        ldy best_i
        sty best_i+1
        sta best_d
        stx best_i
        jmp pi_next
pi_2nd  cmp best_d+1
        bcs pi_next
        sta best_d+1
        stx best_i+1
pi_next dex
        bpl pi_loop
        ldx #1
pi_set  ldy best_i,x
        bmi pi_none
        lda #$80             ; in the middle of its tile
        sta obj_xl+NOBJ,x
        sta obj_yl+NOBJ,x
        lda item_x,y
        sta obj_xh+NOBJ,x
        lda item_y,y
        sta obj_yh+NOBJ,x
        lda item_kind,y
        sta obj_shape+NOBJ,x
        tya
        sta obj_item+NOBJ,x
        lda #ST_ITEM
        bne +
pi_none lda #0
+       sta obj_state+NOBJ,x
        dex
        bpl pi_set
        rts

; Every step: take any pickup (a cyborg's drop or one from the map) within
; 3/8 of a tile. A medkit stays if health is full.
pickups ldx #NVOBJ-1
pk_loop lda obj_state,x
        cmp #ST_DROP
        bcc pk_next
        lda posx
        sec
        sbc obj_xl,x
        sta t
        lda posx+1
        sbc obj_xh,x
        jsr pk_near
        bcs pk_next
        lda posy
        sec
        sbc obj_yl,x
        sta t
        lda posy+1
        sbc obj_yh,x
        jsr pk_near
        bcs pk_next
        jsr take
pk_next dex
        bpl pk_loop
        rts

; A (hi), t (lo): a signed 8.8 distance. C clear if under 3/8 of a tile.
pk_near cmp #$ff
        bne +
        lda t                ; negative: negate the low byte
        eor #$ff
        clc
        adc #1
        bcs pk_far           ; exactly -1.0
        sta t
        lda #0
+       cmp #0
        bne pk_far
        lda t
        cmp #$60
        rts
pk_far  sec
        rts

; X = object: take the pickup it shows.
take    lda obj_shape,x
        cmp #SH_MEDKIT
        bne tk_ammo
        lda health
        cmp #START_HP
        bcs tk_no            ; full health: leave it
        adc #MEDKIT_HP
        cmp #START_HP+1
        bcc +
        lda #START_HP
+       sta health
        jmp tk_done
tk_ammo lda #KILL_AMMO       ; a cyborg's drop, or a crate
        cpx #NOBJ
        bcc +
        lda #CRATE_AMMO
+       clc
        adc ammo
        cmp #100
        bcc +
        lda #99
+       sta ammo
tk_done lda #0
        sta obj_state,x
        cpx #NOBJ
        bcc +
        ldy obj_item,x
        sta item_live,y
+       lda #1
        sta hud_dirty
        lda #SFX_PICK
        sta sfx_req
        lda #7               ; yellow flash in the border
        sta $d020
        lda #3
        sta flash
tk_no   rts

; Pickups in the map: tile X, tile Y, shape.
item_x    .byte 13, 14,  1,  7, 12,  2, 10,  6
item_y    .byte  4,  1, 10, 12, 12, 14, 14,  4
item_kind .byte SH_AMMO, SH_MEDKIT, SH_MEDKIT, SH_AMMO, SH_MEDKIT, SH_AMMO, SH_AMMO, SH_AMMO
        .cerror * - item_kind != NITEMS, "item table"
best_d    .fill 2
best_i    .fill 2

; Sprite slots 1 + 2k (top) and 2 + 2k (bottom) of bank A, for cyborg k.
img_lo  .byte <(SPRITES_A + 64), <(SPRITES_A + 192), <(SPRITES_A + 320), <(SPRITES_A + 448)
img_hi  .byte >(SPRITES_A + 64), >(SPRITES_A + 192), >(SPRITES_A + 320), >(SPRITES_A + 448)

; --------------------------------------------------------------------------
; Input, movement and collision: all on the C64.

input
        lda gun_anim         ; firing animation runs down
        beq +
        dec gun_anim
+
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
+       lda joy              ; fire, on the press only
        and #FIRE
        bne +
        lda oldjoy
        and #FIRE
        beq +
        jsr use_or_shoot
+       lda joy
        sta oldjoy
        rts

; A = direction relative to the view angle.
move    inc gun_step         ; the gun bobs as you walk
        clc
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
        jsr passable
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
        jsr passable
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

; A = map index. Returns A = 0 (Z set) if it can be walked through:
; empty, or a door that is all the way open. Keeps X.
passable
        tay
        lda map,y
        beq ++
        cmp #$40
        bcc +
        cmp #$60
        bcs +
        and #$0f
        tay
        lda door_open,y
        eor #$ff             ; 0 only when fully open
        rts
+       lda #1
+       rts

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

; Fire: open a door just ahead (0.74 tiles), otherwise shoot.
use_or_shoot
        ldy angle
        lda cos_tab,y
        jsr reach
        clc
        adc posx
        tya
        adc posx+1
        sta probe
        lda angle
        sec
        sbc #64
        tay
        lda cos_tab,y
        jsr reach
        clc
        adc posy
        tya
        adc posy+1
        asl a
        asl a
        asl a
        asl a
        ora probe
        tay
        lda map,y
        cmp #EXIT_TILE       ; the exit switch: level done
        bne +
        lda #G_CLEAR
        sta gstate
        lda #1               ; show the message
        sta hud_dirty
        lda #SFX_EXIT
        sta sfx_req
        rts
+       cmp #$40
        bcc shoot
        cmp #$60
        bcs shoot
        and #$0f
        tax
        jmp open_door

; Hit scan: the nearest enemy on screen that covers the centre of the view.
; The list is sorted nearest first.
shoot   lda ammo             ; out of ammo: just a click
        bne +
        lda #SFX_EMPTY
        sta sfx_req
        rts
+       dec ammo
        lda #SFX_SHOT
        sta sfx_req
        lda #GUN_TICKS
        sta gun_anim
        lda #1
        sta hud_dirty
        lda #1               ; white flash in the border
        sta $d020
        lda #3
        sta flash
        lda #2               ; light the walls for the next two frames
        sta light_req
        ldx #0
-       cpx nvis
        beq shot_miss
        ldy ord,x
        lda vis_obj,y        ; only live cyborgs can be hit
        sty idx
        tay
        lda obj_state,y
        ldy idx
        cmp #ST_IDLE
        beq +
        cmp #ST_CHASE
        bne shot_next
+       lda vis_h,y          ; half its width on screen, plus a little slack
        sty idx
        tay
        lda spr_hit,y
        sta t
        ldy idx
        lda vis_sxlo,y       ; distance from the centre, 160
        sec
        sbc #160
        sta t2
        lda vis_sxhi,y
        sbc #0
        beq shot_pos
        cmp #$ff
        bne shot_next
        lda t2               ; negative: compare -d - 1 with the width
        eor #$ff
        cmp t
        bcc shot_hit
        bcs shot_next
shot_pos
        lda t2
        cmp t
        bcc shot_hit
shot_next
        inx
        jmp -
shot_hit
        lda vis_dlo,y        ; its middle hidden by the wall in the centre?
        cmp COP+$80+20
        lda vis_dhi,y
        sbc COP+$a8+20
        bcc +
        jmp shot_next
+       lda vis_obj,y
        tay
        lda #ST_DYING
        sta obj_state,y
        lda #FX_PLASMA       ; sparks where it was hit; it collapses, then blows
        jsr emit_obj
        lda #SFX_CRASH
        sta sfx_req
        lda #DIE_TICKS
        sta obj_timer,y
        dec cyborgs
        lda #1
        sta hud_dirty
shot_done
        rts
shot_miss
        jmp emit_miss        ; dust where the shot meets the wall

; Signed byte A -> A (lo), Y (hi) = A * 1.5, as an 8.8 offset.
reach   sta t
        ldy #0
        cmp #$80
        bcc +
        ldy #$ff
+       sty t2
        cmp #$80
        ror a
        clc
        adc t
        pha
        lda t2
        adc t2
        tay
        pla
        rts

; --------------------------------------------------------------------------
; Doors, after Wolf3D's WL_ACT1.C: open, hold, close, and reopen if anything
; is in the doorway.

doors_update
        ldx #NDOORS-1
dr_loop lda door_state,x
        beq dr_next
        cmp #D_OPENING
        bne dr_open
        lda door_open,x
        clc
        adc #DOOR_STEP
        bcc +
        lda #D_OPEN
        sta door_state,x
        lda #DOOR_HOLD
        sta door_timer,x
        lda #$ff
+       sta door_open,x
        jmp dr_next
dr_open cmp #D_OPEN
        bne dr_close
        dec door_timer,x
        bne dr_next
        jsr door_occupied
        beq +
        inc door_timer,x     ; someone's in it: try again next frame
        jmp dr_next
+       lda #D_CLOSING
        sta door_state,x
        lda #SFX_DOOR
        sta sfx_req
        jmp dr_next
dr_close
        jsr door_occupied
        beq +
        lda #D_OPENING
        sta door_state,x
        jmp dr_next
+       lda door_open,x
        sec
        sbc #DOOR_STEP
        bcs +
        lda #D_CLOSED
        sta door_state,x
        lda #0
+       sta door_open,x
dr_next dex
        bpl dr_loop
        rts

; X = door. Returns A != 0 if the player or a live enemy is in its tile.
door_occupied
        lda posy+1
        asl a
        asl a
        asl a
        asl a
        ora posx+1
        cmp door_tile,x
        beq dr_occ
        ldy #NOBJ-1
-       lda obj_state,y      ; live cyborgs only: drops don't block
        beq +
        cmp #ST_DYING
        bcs +
        lda obj_yh,y
        asl a
        asl a
        asl a
        asl a
        ora obj_xh,y
        cmp door_tile,x
        beq dr_occ
+       dey
        bpl -
        lda #0
        rts
dr_occ  lda #1
        rts

; X = door: start it opening, or keep an open one open for longer.
open_door
        lda door_state,x
        cmp #D_OPEN
        bne +
        lda #DOOR_HOLD
        sta door_timer,x
        rts
+       cmp #D_OPENING
        beq +
        lda #D_OPENING
        sta door_state,x
        lda #SFX_DOOR
        sta sfx_req
+       rts

; --------------------------------------------------------------------------
; Enemies, after Wolf3D's stand / chase states (WL_ACT2.C): idle until the
; player is in sight, then close in, opening doors on the way.

enemies_update
        ldx #NOBJ-1
en_loop lda obj_state,x
        cmp #ST_IDLE
        bne +
        lda COP+$60,x        ; line of sight from the last cast
        and #$40
        beq en_next
        lda #ST_CHASE
        sta obj_state,x
        jsr rand             ; reaction time before the first shot
        and #31
        clc
        adc #25
        sta obj_atk,x
        jmp en_next
+       cmp #ST_CHASE
        bne +
        jsr chase
        jsr attack
        jmp en_next
+       cmp #ST_DYING
        bne en_next
        dec obj_timer,x
        bne en_next
        txa                  ; the wreck explodes: debris and sparks
        tay
        lda #FX_EXPLODE
        jsr emit_obj
        lda #SFX_DIE
        sta sfx_req
        lda #ST_DROP         ; it leaves an ammo drop
        sta obj_state,x
en_next dex
        bpl en_loop
        rts

; X = enemy. Step towards the player on each axis, stopping 3/4 of a tile off.
chase   sec
        lda posx
        sbc obj_xl,x
        sta dx
        lda posx+1
        sbc obj_xh,x
        sta dx+1
        sec
        lda posy
        sbc obj_yl,x
        sta dy
        lda posy+1
        sbc obj_yh,x
        sta dy+1
        lda dx
        ldy dx+1
        jsr axis_class
        sta cx
        lda dy
        ldy dy+1
        jsr axis_class
        sta cy
        cmp #2
        beq ch_go
        lda cx
        cmp #2
        beq ch_go
        rts                  ; close enough on both axes
ch_go   lda obj_detour,x     ; going round something?
        beq ch_x
        dec obj_detour,x
        lda obj_detaxis,x
        bmi +
        jsr side_x           ; slide along X, keep trying Y
        lda cy
        beq ch_done
        lda dy+1
        jsr dir_step
        jmp en_try_y
+       jsr side_y           ; slide along Y, keep trying X
        lda cx
        beq ch_done
        lda dx+1
        jsr dir_step
        jmp en_try_x
ch_x    lda cx
        beq ch_y
        lda dx+1
        jsr dir_step
        jsr en_try_x
        beq ch_y             ; moved
        lda cy               ; blocked, and no Y move wanted: go round
        bne ch_y
        lda #$80
        sta obj_detaxis,x
        lda #DETOUR
        sta obj_detour,x
        jmp side_y
ch_y    lda cy
        beq ch_done
        lda dy+1
        jsr dir_step
        jsr en_try_y
        beq ch_done
        lda cx
        bne ch_done
        lda #0
        sta obj_detaxis,x
        lda #DETOUR
        sta obj_detour,x
        jmp side_x
ch_done rts

; Blocked head-on, like Wolf3D's SelectChaseDir trying another direction:
; commit to sliding sideways for DETOUR frames, switching sides if that is
; blocked too.
side_x  lda obj_side,x
        jsr dir_step
        jsr en_try_x
        beq +
        lda obj_side,x
        eor #$80
        sta obj_side,x
+       rts
side_y  lda obj_side,x
        jsr dir_step
        jsr en_try_y
        beq +
        lda obj_side,x
        eor #$80
        sta obj_side,x
+       rts

; A bit 7 = sign -> A (lo), Y (hi) = +/- ESPEED.
dir_step
        bmi +
        lda #ESPEED
        ldy #0
        rts
+       lda #256-ESPEED
        ldy #$ff
        rts

; A (lo), Y (hi) = signed distance. A = 0 under 1/16 tile, 1 under 2
; tiles (close enough: cyborgs stop there and shoot, like Wolf3D's guards),
; 2 further.
axis_class
        cpy #0
        beq ac_pos
        cpy #1
        beq ac_small
        cpy #$ff
        beq ac_neg
        cpy #$fe             ; -2 .. -1: under 2 tiles unless exactly -2
        bne ac_far
        cmp #0
        bne ac_small
ac_far  lda #2
        rts
ac_neg  eor #$ff             ; -1 .. 0: magnitude = -value
        clc
        adc #1
        beq ac_small         ; exactly -1
ac_pos  cmp #$10
        bcc ac_tiny
ac_small
        lda #1
        rts
ac_tiny lda #0
        rts

; X = enemy, A/Y = step. Move along X if the tile ahead is free; if it is
; a door, open it. Returns A = 0 (Z set) if it moved.
en_try_x
        sta stp
        sty stp+1
        clc
        lda obj_xl,x
        adc stp
        sta nx
        lda obj_xh,x
        adc stp+1
        sta nx+1
        jsr en_probe
        sta probe
        lda obj_yh,x
        asl a
        asl a
        asl a
        asl a
        ora probe
        sta idx
        jsr passable
        bne en_blocked
        lda nx
        sta obj_xl,x
        lda nx+1
        sta obj_xh,x
        inc obj_walk,x       ; one step further through the walk
        lda #0               ; moved
        rts

en_try_y
        sta stp
        sty stp+1
        clc
        lda obj_yl,x
        adc stp
        sta nx
        lda obj_yh,x
        adc stp+1
        sta nx+1
        jsr en_probe
        asl a
        asl a
        asl a
        asl a
        ora obj_xh,x
        sta idx
        jsr passable
        bne en_blocked
        lda nx
        sta obj_yl,x
        lda nx+1
        sta obj_yh,x
        inc obj_walk,x       ; one step further through the walk
        lda #0               ; moved
        rts

en_blocked
        ldy idx
        lda map,y
        cmp #$40
        bcc +
        cmp #$60
        bcs +
        and #$0f
        stx save_x
        tax
        jsr open_door
        ldx save_x
+       lda #1               ; blocked
        rts

; Tile coordinate OMARGIN ahead of nx in the direction of stp.
en_probe
        lda stp+1
        bmi +
        clc
        lda nx
        adc #OMARGIN
        lda nx+1
        adc #0
        rts
+       sec
        lda nx
        sbc #OMARGIN
        lda nx+1
        sbc #0
        rts

; --------------------------------------------------------------------------
; Enemy fire, after Wolf3D's T_Shoot (WL_ACT2.C): an enemy that can see the
; player shoots after a cooldown; the nearer it is, the likelier a hit and
; the more it hurts. X = enemy, kept.

attack  lda obj_fire,x       ; muzzle flash on the sprite
        beq +
        dec obj_fire,x
+       lda gstate
        bne at_done
        lda obj_atk,x
        beq +
        dec obj_atk,x
at_done rts
+       lda COP+$60,x        ; needs a clear line of sight
        and #$40
        beq at_done
        lda posx+1           ; distance in tiles: the larger axis
        sec
        sbc obj_xh,x
        bcs +
        eor #$ff
        adc #1
+       sta t
        lda posy+1
        sec
        sbc obj_yh,x
        bcs +
        eor #$ff
        adc #1
+       cmp t
        bcs +
        lda t
+       cmp #8               ; out of range
        bcs at_done
        sta t
        lda #8
        sta obj_fire,x
        lda #SFX_ZAP
        sta sfx_req
        jsr rand             ; next shot in 0.8-2.1 s
        and #63
        clc
        adc #40
        sta obj_atk,x
        jsr rand             ; a plasma bolt: aimed, or (C set) wide.
        ldy t                ; Nearer cyborgs aim well more often.
        cmp hit_chance,y
        jmp bolt_fire

; A = damage to the player.
damage  sta t
        lda #SFX_HURT
        sta sfx_req
        lda #2               ; red flash in the border
        sta $d020
        lda #6
        sta flash
        lda #1
        sta hud_dirty
        lda health
        sec
        sbc t
        bcs +
        lda #0
+       sta health
        bne +
        lda #G_DEAD          ; destroyed: the border stays red
        sta gstate
        lda #0
        sta flash
+       rts

;                   distance in tiles: 0    1    2    3    4    5    6    7
hit_chance .byte                     230, 210, 190, 170, 150, 130, 110, 90
dmg_mask   .byte                       7,   7,   7,   7,   3,   3,   3,   3
dmg_base   .byte                       6,   6,   4,   4,   2,   2,   2,   2

; 8-bit Galois LFSR: A = next random number (1-255). Keeps X and Y.
rand    lda seed
        asl a
        bcc +
        eor #$1d
+       sta seed
        rts

; Game over: fire (pressed, not held) starts a new game.
restart_check
        .if DEMO
        jsr demo_joy
        .else
        lda $dc00
        .fi
        sta joy
        and #FIRE
        bne +
        lda oldjoy
        and #FIRE
        beq +
        sei
        ldx #$ff
        txs
        jmp new_game
+       lda joy
        sta oldjoy
        rts

; --------------------------------------------------------------------------
; Status bar in character row 24 of both bitmaps: 3 x 5 glyphs, one per
; cell, coloured through screen RAM. Redrawn only when something changes.

hud_update
        lda #0
        sta hud_dirty
        lda gstate
        bne hud_msg
        ldx #39
-       lda hud_tmpl,x
        sta hud_buf,x
        lda hud_cols,x
        sta SCREEN_A+960,x
        sta SCREEN_B+960,x
        dex
        bpl -
        lda health
        ldx #8
        jsr put3
        lda ammo
        ldx #19
        jsr put2
        lda cyborgs
        ora #$30
        sta hud_buf+32
        jmp hud_show
hud_msg ldx #39
-       cmp #G_DEAD
        bne +
        lda msg_dead,x
        ldy #$a0             ; light red
        bne ++
+       lda msg_clear,x
        ldy #$d0             ; light green
+       sta hud_buf,x
        tya
        sta SCREEN_A+960,x
        sta SCREEN_B+960,x
        lda gstate
        dex
        bpl -
hud_show
        ldx #39
-       lda hud_buf,x
        jsr hud_glyph
        dex
        bpl -
        rts

; A = 0-255 -> three digits at hud_buf+X (put2: two digits, A < 100).
put3    ldy #$2f
        sec
-       iny
        sbc #100
        bcs -
        adc #100
        pha
        tya
        sta hud_buf,x
        pla
        inx
put2    ldy #$2f
        sec
-       iny
        sbc #10
        bcs -
        adc #10
        pha
        tya
        sta hud_buf,x
        pla
        ora #$30
        sta hud_buf+1,x
        rts

; A = screen code, X = cell 0-39: draw the glyph in both bitmaps. Keeps X.
hud_glyph
        sta src
        lda #0
        sta src+1
        asl src
        rol src+1
        asl src
        rol src+1
        asl src
        rol src+1
        lda src
        clc
        adc #<hud_font
        sta src
        lda src+1
        adc #>hud_font
        sta src+1
        lda cell_lo,x
        sta dsta
        sta dstb
        lda cell_hi,x
        sta dsta+1
        clc
        adc #(BITMAP_B - BITMAP_A) >> 8
        sta dstb+1
        ldy #7
-       lda (src),y
        sta (dsta),y
        sta (dstb),y
        dey
        bpl -
        rts

cell_lo .for c := 0, c < 40, c += 1
        .byte <(BITMAP_A + 24 * 320 + c * 8)
        .next
cell_hi .for c := 0, c < 40, c += 1
        .byte >(BITMAP_A + 24 * 320 + c * 8)
        .next

        .enc "screen"        ; lower case: screen codes 1-26, as in hud_font
hud_tmpl .text " health 000   ammo 00   cyborgs 0"
        .fill 40 - (* - hud_tmpl), $20
msg_dead .text "   destroyed - press fire to restart"
        .fill 40 - (* - msg_dead), $20
msg_clear .text "   exit reached - fire to play again"
        .fill 40 - (* - msg_clear), $20
        .enc "none"
hud_cols .byte 0             ; screen RAM colours: labels light grey,
        .fill 6, $f0         ; health light green, ammo yellow, cyborgs
        .byte 0              ; light red
        .fill 3, $d0
        .fill 3, 0
        .fill 4, $f0
        .byte 0
        .fill 2, $70
        .fill 3, 0
        .fill 7, $f0
        .byte 0, $a0
        .fill 7, 0
        .cerror * - hud_cols != 40, "hud_cols"

; --------------------------------------------------------------------------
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
SHOOT = $ef
NONE  = $ff
demo_script                  ; east, south (past an ammo crate), west, open the
                             ; door, go through,
                             ; turn to face the cyborgs and fire, then walk over
                             ; what they drop
        .byte UP, 68, RIGHT, 21, UP, 51, RIGHT, 21, UP, 51
        .byte LEFT, 21, NONE, 5, SHOOT, 2, NONE, 50, UP, 45
        .byte LEFT, 21, NONE, 40
        .byte SHOOT, 2, NONE, 30, SHOOT, 2, NONE, 30, SHOOT, 2, NONE, 30
        .byte RIGHT, 30, SHOOT, 2, NONE, 30, LEFT, 30
        .byte UP, 36, NONE, 25   ; walk over a drop
        .byte NONE, 1, 0, 0

; --------------------------------------------------------------------------

        .enc "screen"
msg_nocop
        .text "no coprocessor (protocol 7) at $de00", 0
        .enc "none"

; 16 x 16 map: 0 empty, $01-$3f wall, $40-$4f door 0-15 crossed east-west,
; $50-$5f door crossed north-south.
map     .byte 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,2,2,0,0,0,$41,0,0,3,0,3,0,1
        .byte 1,0,0,2,2,0,0,0,1,0,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,1,0,0,3,0,3,0,1
        .byte 1,1,1,$50,1,1,1,1,1,1,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,1,1,$52,1,1,1
        .byte 1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1
        .byte 1,0,0,4,0,0,4,0,0,1,0,0,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,0,2,2,2,0,1
        .byte 1,0,0,4,0,0,4,0,0,1,0,2,0,0,0,1
        .byte 1,0,0,0,0,0,0,0,0,1,0,2,0,2,0,1
        .byte 1,1,1,$53,1,1,1,1,$54,1,0,0,0,2,0,1
        .byte 1,0,0,0,0,0,0,1,0,0,0,0,0,0,0,1
        .byte 1,1,1,1,1,1,1,1,1,1,1,1,5,1,1,1

; Enemy spawn points (8.8 tiles).
; x: [7.5, 5.0, 12.5, 13.5, 4.5, 12.5]
; y: [8.5, 11.5, 2.5, 9.5, 14.5, 12.5]
spawn_xl .byte $80, $00, $80, $80, $80, $80
spawn_xh .byte $07, $05, $0c, $0d, $04, $0c
spawn_yl .byte $80, $80, $80, $80, $80, $80
spawn_yh .byte $08, $0b, $02, $09, $0e, $0c

state_col .byte 0, 3, 2, 7   ; dead, idle (cyan), chase (red), dying
dying_col .byte 1, 7, 1, 8, 1, 7, 2, 0
shape_col .byte 2, 7         ; medkit red cross, ammo yellow rounds
bit_tab   .byte 1, 2, 4, 8, 16, 32, 64, 128
pair_tab  .byte 12, 48, 192 ; cyborg k: sprites 2k + 2 and 2k + 3
; Pose by walk phase: stand, left leg up, stand, right leg up.
walk_pose .byte 0, 1, 0, 2
; by ticks left: recoil 5, buckle 6, slump 6, then the wreck until it blows
die_pose  .byte SH_DIE+3
        .fill 13, SH_DIE+3
        .fill 6, SH_DIE+2
        .fill 6, SH_DIE+1
        .fill 5, SH_DIE

        .include "tables.inc"

; Variables.
door_open   .fill NDOORS
door_state  .fill NDOORS
door_timer  .fill NDOORS
door_tile   .fill NDOORS
obj_xl      .fill NVOBJ
obj_xh      .fill NVOBJ
obj_yl      .fill NVOBJ
obj_yh      .fill NVOBJ
obj_state   .fill NVOBJ
obj_timer   .fill NOBJ
obj_side    .fill NOBJ
obj_detour  .fill NOBJ
obj_detaxis .fill NOBJ
obj_atk     .fill NOBJ       ; ticks until it may shoot
obj_fire    .fill NOBJ       ; ticks of muzzle flash left
obj_walk    .fill NOBJ       ; counts moves: bits 3-4 are the walk phase
obj_shape   .fill NVOBJ      ; shape sent to the coprocessor
obj_item    .fill NVOBJ      ; objects 6-7: which pickup they show
item_live   .fill NITEMS     ; pickups not yet taken
gun_anim    .fill 1          ; ticks of firing animation left
gun_step    .fill 1          ; counts player moves, for the bob
hud_buf     .fill 40
vis_obj     .fill 8
vis_dlo     .fill 8
vis_dhi     .fill 8
vis_sxlo    .fill 8
vis_sxhi    .fill 8
vis_h       .fill 8
ord         .fill 8
sh_x        .fill 8
sh_y        .fill 8
sh_ptr      .fill 8
sh_col      .fill 8
sh_armour   .byte 15         ; $D025 for the frame being drawn
lit         .byte 0          ; this frame's muzzle light: 0, 1 or 2 steps
light_req   .byte 0          ; frames of it still to come
last_lit    .byte 0, 0       ; lit as each buffer last drew it
relit       .byte 0          ; set: it differs this time
armour_col  .byte 15, 1, 1   ; by lit: light grey, white
; fog level (1 normal .. 3) by distance in whole tiles, up to FOG_FAR
; colour RAM (ceiling and floor) by row: the floor darkens to the horizon
row_col     .fill 12, CEIL_COL
            .byte FOG_COL, FOG_COL
            .fill 10, FLOOR_COL
fog_of      .byte 1, 1, 1, 1, 2, 2, 2, 2, 3
sh_en       .fill 1
sh_msb      .fill 1
sh_xexp     .fill 1
sh_yexp     .fill 1
cur_ptr     .fill 8          ; sprite pointers shown this frame
old_hc      .fill 80         ; per buffer and column: half height drawn,
old_col     .fill 80         ; the colours in its screen RAM,
old_dlo     .fill 80         ; and what the coprocessor said for it
old_dhi     .fill 80
old_tile    .fill 80
old_tex     .fill 80

        .cerror * > TEXTURES, "code runs into the textures"

; --------------------------------------------------------------------------
; Column code: one block per buffer and screen half (X = column * 8 within
; the half). Unit i draws row pairs 47 - i and 48 + i: it looks up the
; texel row for this height once, then loads the texel byte from the
; texture column and from its flipped twin, and writes each to both pixel
; rows of its row pair. 39 cycles for 4 pixel rows.

bmrow   .function bm, r
        .endf bm + (r >> 2) * 320 + (r & 3) * 2

colcode .macro bm
        .for i := 0, i < HALF, i += 1
        ldy h2
        lda rowt(HALF - 1 - i),y
        tay
        lda (tcol),y
        sta bmrow(\bm, HALF - 1 - i),x
        sta bmrow(\bm, HALF - 1 - i) + 1,x
        lda (tcolf),y
        sta bmrow(\bm, HALF + i),x
        sta bmrow(\bm, HALF + i) + 1,x
        .next
        rts
        .endm

        .cerror SPRITES_A + NSLOTS * 64 > CODE_COLS, "sprite slots overlap the column code"
        .cerror SPRITES_B + NSLOTS * 64 > GUN_B, "sprite slots overlap the gun frames"

        * = CODE_COLS
col_a_l #colcode BITMAP_A
col_a_r #colcode BITMAP_A + 160
col_b_l #colcode BITMAP_B
col_b_r #colcode BITMAP_B + 160
        .cerror col_a_r - col_a_l != HALF * UNIT + 1, "column code is not UNIT bytes a unit"
        .cerror * > GUN_A, "column code runs into the gun frames"

        * = GUN_A
        .include "gun.inc"
        .cerror * > BITMAP_A, "gun frames overlap bitmap A"

        * = SOUND_CODE       ; RAM the VIC can't see (character ROM there)
        .include "sound.asm"
        .include "sound.inc"
        .include "particles.asm"
        .cerror * > BITMAP_B, "sound and particles run into bitmap B"

        * = ROWT_47
        .include "rowt_47.inc"

        * = TEXTURES
        .include "textures.inc"
        .cerror tex_door != TEXTURES + $1000, "texture layout"
        .cerror * > SCREEN_A, "textures run into screen A"

        * = HIGH_STASH
        .include "high.inc"
        .cerror * != HIGH_STASH + 3 * $800 + 15 * 128, "high block layout"
        .cerror * > HIGH_STASH + $1f80, "high block runs into the vectors"

        * = ROWT_LO
        .include "rowt_lo.inc"
        .cerror * != ROWT_LO + 32 * 128, "texel rows 0-31"
