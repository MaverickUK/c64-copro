; particles.asm - plasma bolts and particle plotting (C64 side).
;
; The coprocessor moves the particles and projects them and the bolts into
; a list of plots (column, row pair, pixel, colour), already clipped against
; the walls. The C64 owns the bolts as game objects and draws every plot:
;
; - over a wall, as bit pair 11, whose colour comes from colour RAM. Walls
;   never use 11, so only the particle changes colour. Colour RAM is shared
;   by both buffers, so those changes wait for the flip (fx_flip).
; - over ceiling or floor, as bit pair 01, whose colour comes from screen
;   RAM. Those cells show only 11, so nothing else changes.
; - cells that are part wall, part ceiling or floor are skipped.
;
; Every byte changed is saved first and put back (fx_restore) before the
; next frame is drawn into that buffer, so the wall drawer can keep skipping
; unchanged columns.

NBOLT     = 4
BOLT_LIFE = 120              ; ticks: about 15 tiles
FX_EXPLODE = 1
FX_PUFF    = 2
FX_PLASMA  = 3
FX_SAVES  = 127              ; bytes saved per buffer
FX_COLS   = 63               ; colour RAM cells per buffer

fxp       = $62              ; zero page: pointer for plotting
fxi       = $64              ; zero page: pointer for the interrupt

; ---------------------------------------------------------------- bolts

; X = enemy: fire a bolt from it towards the player. Y = distance in tiles
; (for damage), C clear = aimed well, set = a wide miss.
bolt_fire
        php
        sty fx_t
        ldy #NBOLT-1         ; a free slot
-       lda bolt_life,y
        beq +
        dey
        bpl -
        plp
        rts                  ; all four in flight
+       lda obj_xl,x
        sta bolt_xl,y
        lda obj_xh,x
        sta bolt_xh,y
        lda obj_yl,x
        sta bolt_yl,y
        lda obj_yh,x
        sta bolt_yh,y
        lda #BOLT_LIFE
        sta bolt_life,y
        lda #3               ; spread: small, or wide for a miss
        plp
        bcc +
        lda #31
+       sta fx_t2
        lda COP2+$70,x       ; unit vector to the player (127 = 1) / 8:
        jsr bolt_speed       ; about 1/8 tile a tick
        sta bolt_vx,y
        lda COP2+$78,x
        jsr bolt_speed
        sta bolt_vy,y
        sty fx_t3
        ldy fx_t             ; damage, from the distance when fired
        jsr rand
        and dmg_mask,y
        clc
        adc dmg_base,y
        ldy fx_t3
        sta bolt_dmg,y
        rts

; A = signed component (127 = 1): A / 8, plus a random spread.
bolt_speed
        cmp #$80             ; arithmetic shift right 3
        ror a
        cmp #$80
        ror a
        cmp #$80
        ror a
        sta fx_t4
        jsr rand
        and fx_t2
        sec
        sbc fx_t2            ; -spread .. 0, then centre it
        sta fx_t5
        lda fx_t2
        lsr a
        clc
        adc fx_t5
        clc
        adc fx_t4
        rts

; Every step: move the bolts; they burst on walls, closed doors and you.
bolts_update
        ldx #NBOLT-1
bu_loop lda bolt_life,x
        bne +
        jmp bu_next
+       dec bolt_life,x
        bne +
        jmp bu_next          ; spent
+       lda bolt_vx,x        ; X += vx (sign extended)
        ldy #0
        cmp #$80
        bcc +
        dey
+       clc
        adc bolt_xl,x
        sta bolt_xl,x
        tya
        adc bolt_xh,x
        sta bolt_xh,x
        lda bolt_vy,x
        ldy #0
        cmp #$80
        bcc +
        dey
+       clc
        adc bolt_yl,x
        sta bolt_yl,x
        tya
        adc bolt_yh,x
        sta bolt_yh,x
        and #$f0             ; off the map: gone
        bne bu_kill
        lda bolt_xh,x
        and #$f0
        bne bu_kill
        lda bolt_yh,x        ; a wall, or a door that isn't open?
        asl a
        asl a
        asl a
        asl a
        ora bolt_xh,x
        tay
        lda map,y
        beq bu_player
        cmp #$40
        bcc bu_burst
        cmp #$60
        bcs bu_burst
        and #$0f
        tay
        lda door_open,y
        cmp #160
        bcc bu_burst
bu_player
        lda posx             ; within 1/4 tile of the player?
        sec
        sbc bolt_xl,x
        sta t
        lda posx+1
        sbc bolt_xh,x
        jsr bu_near
        bcs bu_next
        lda posy
        sec
        sbc bolt_yl,x
        sta t
        lda posy+1
        sbc bolt_yh,x
        jsr bu_near
        bcs bu_next
        lda gstate
        bne bu_burst
        stx fx_t
        lda bolt_dmg,x
        jsr damage
        ldx fx_t
bu_burst
        lda #FX_PLASMA
        jsr emit_bolt
bu_kill lda #0
        sta bolt_life,x
bu_next dex
        bmi +
        jmp bu_loop
+       rts

; A (hi), t (lo): signed 8.8. C clear if under 1/4 tile.
bu_near cmp #$ff
        bne +
        lda t
        eor #$ff
        clc
        adc #1
        bcs bu_far
        sta t
        lda #0
+       cmp #0
        bne bu_far
        lda t
        cmp #$40
        rts
bu_far  sec
        rts

; ------------------------------------------------------------ emitting

; X = bolt, A = effect: a burst where it is, at chest height.
emit_bolt
        ldy bolt_xl,x
        sty COP2+$81
        ldy bolt_xh,x
        sty COP2+$82
        ldy bolt_yl,x
        sty COP2+$83
        ldy bolt_yh,x
        sty COP2+$84
        ldy #$73
        sty COP2+$85
        sta COP2+$86
        rts

; Y = object, A = effect: a burst where it stands, at chest height.
emit_obj
        pha
        lda obj_xl,y
        sta COP2+$81
        lda obj_xh,y
        sta COP2+$82
        lda obj_yl,y
        sta COP2+$83
        lda obj_yh,y
        sta COP2+$84
        lda #$60
        sta COP2+$85
        pla
        sta COP2+$86
        rts

; A shot that hit nothing: dust where it meets the wall, at eye height.
emit_miss
        lda #$80
        sta COP2+$85
        lda #FX_PUFF
        sta COP2+$87
        rts

; For send: the bolts in flight, and the ticks since the last cast.
send_fx lda fx_dt
        sta COP2+$80
        ldy #0
        ldx #NBOLT-1
-       lda bolt_life,x
        beq +
        tya
        asl a
        asl a
        sty fx_t
        tay
        lda bolt_xl,x
        sta COP2+$90,y
        lda bolt_xh,x
        sta COP2+$91,y
        lda bolt_yl,x
        sta COP2+$92,y
        lda bolt_yh,x
        sta COP2+$93,y
        ldy fx_t
        iny
+       dex
        bpl -
        sty COP2+$88
        rts

; ------------------------------------------------------------ drawing

; Before drawing into the back buffer: put back what the last particles
; there changed, newest first.
fx_restore
        ldx back
        ldy fx_base,x        ; first entry of this buffer
        lda fx_nsave,x
        beq fr_done
        clc
        adc fx_base,x
        tax                  ; one past the last
-       dex
        lda fx_lo,x
        sta fxp
        lda fx_hi,x
        sta fxp+1
        lda fx_val,x
        ldy #0
        sta (fxp),y
        txa
        ldy back
        cmp fx_base,y
        bne -
fr_done ldx back
        lda #0
        sta fx_nsave,x
        rts

; After drawing: plot the coprocessor's list into the back buffer.
fx_plot ldx back
        lda #0
        sta fx_nsave,x
        sta fx_ncol,x
        lda COP2+$a0         ; how many
        beq fp_done
        sta fx_n
        sta COP2+$a0         ; read from the start
fp_loop lda COP2+$a1         ; column
        sta fx_col
        lda COP2+$a1         ; row pair
        sta fx_row
        lda COP2+$a1         ; pixel | colour << 2
        sta fx_bits
        jsr fx_one
        dec fx_n
        bne fp_loop
fp_done rts

fx_one  lda fx_col           ; how far the wall reaches in this column
        ldx back
        beq +
        clc
        adc #40
+       tay
        lda #HALF
        sec
        sbc old_hc,y
        sta fx_top           ; wall: row pairs top .. bot-1
        lda #HALF
        clc
        adc old_hc,y
        sta fx_bot
        lda fx_row
        and #$fc             ; the cell's first row pair
        sta fx_t
        cmp fx_bot
        bcs fo_open          ; below the wall
        clc
        adc #4
        cmp fx_top
        bcc fo_open          ; above it
        beq fo_open
        lda fx_t
        cmp fx_top
        bcc fo_skip          ; part wall, part not
        clc
        adc #4
        cmp fx_bot
        beq fo_wall
        bcc fo_wall
fo_skip rts

fo_wall lda #$80             ; bit pair 11, colour from colour RAM
        bne +
fo_open lda #0               ; bit pair 01, colour from screen RAM
+       sta fx_mode
        lda fx_row           ; bitmap address of the row pair's first row
        lsr a
        lsr a
        sta fx_cell
        tay
        lda fx_col
        tax
        lda cell320_lo,y
        clc
        adc col8_lo,x
        sta fxp
        lda cell320_hi,y
        adc col8_hi,x
        ldx back
        adc bitmap_hi,x
        sta fxp+1
        lda fx_bits
        and #3
        tax
        lda fx_row
        and #3
        asl a
        tay                  ; Y = row within the cell
        lda fx_mode
        bmi +
        lda pix01,x
        bne ++
+       lda pix11,x
+       sta fx_t
        lda pixmask,x
        sta fx_t2
        jsr fx_poke          ; both rows of the pair
        iny
        jsr fx_poke

        lda fx_bits          ; colour
        lsr a
        lsr a
        sta fx_t
        ldy fx_cell
        lda fx_col
        clc
        adc cell40_lo,y
        sta fxp
        lda cell40_hi,y
        adc #0
        sta fxp+1
        bit fx_mode
        bmi fo_cram
        ldx back             ; screen RAM of this buffer: upper nibble
        clc
        adc screen_hi,x
        sta fxp+1
        ldy #0
        lda (fxp),y
        jsr fx_save
        and #$0f
        sta fx_t2
        lda fx_t
        asl a
        asl a
        asl a
        asl a
        ora fx_t2
        sta (fxp),y
        rts
fo_cram ldx back             ; colour RAM: listed for the flip
        lda fx_ncol,x
        cmp #FX_COLS
        bcs fc_done
        inc fx_ncol,x
        clc
        adc fx_cbase,x
        tax
        lda fxp
        sta fx_clo,x
        lda fxp+1
        clc
        adc #>COLRAM
        sta fx_chi,x
        lda fx_t
        sta fx_cnew,x
        lda #CEIL_COL        ; what it goes back to
        ldy fx_cell
        cpy #12
        bcc fc_old
        lda #FLOOR_COL
fc_old  sta fx_cold,x
fc_done rts

; (fxp),Y = (it AND NOT fx_t2) OR fx_t, saving it first.
fx_poke lda (fxp),y
        jsr fx_save
        and fx_t2
        ora fx_t
        sta (fxp),y
        rts

; Save A, the byte at (fxp),Y, in this buffer's list. Keeps A and Y.
fx_save stx fx_sx
        sty fx_sy
        pha
        ldx back
        lda fx_nsave,x
        cmp #FX_SAVES
        bcs fs_full
        inc fx_nsave,x
        clc
        adc fx_base,x
        tax
        tya
        clc
        adc fxp
        sta fx_lo,x
        lda fxp+1
        adc #0
        sta fx_hi,x
        pla
        sta fx_val,x
        ldx fx_sx
        ldy fx_sy
        rts
fs_full pla                  ; full: leave this one unchanged
        pla                  ; (drop the caller's return: no write)
        pla
        ldx fx_sx
        ldy fx_sy
        rts

; In the interrupt, as buffer 'back' is shown: undo the colour RAM of the
; one going away, then set this one's.
fx_flip lda back
        eor #1
        tax
        lda fx_ncol,x
        beq ff_set
        sta fx_fn
        lda fx_cbase,x
        tax
-       lda fx_clo,x
        sta fxi
        lda fx_chi,x
        sta fxi+1
        lda fx_cold,x
        ldy #0
        sta (fxi),y
        inx
        dec fx_fn
        bne -
ff_set  ldx back
        lda fx_ncol,x
        beq ff_done
        sta fx_fn
        lda fx_cbase,x
        tax
-       lda fx_clo,x
        sta fxi
        lda fx_chi,x
        sta fxi+1
        lda fx_cnew,x
        ldy #0
        sta (fxi),y
        inx
        dec fx_fn
        bne -
ff_done rts

pix11   .byte $c0, $30, $0c, $03
pix01   .byte $40, $10, $04, $01
pixmask .byte $3f, $cf, $f3, $fc
bitmap_hi .byte >BITMAP_A, >BITMAP_B
screen_hi .byte >SCREEN_A, >SCREEN_B
fx_base   .byte 0, 128
fx_cbase  .byte 0, 64
cell320_lo .byte <(range(24) * 320)
cell320_hi .byte >(range(24) * 320)
cell40_lo  .byte <(range(24) * 40)
cell40_hi  .byte >(range(24) * 40)
col8_lo    .byte <(range(40) * 8)
col8_hi    .byte >(range(40) * 8)

; Variables.
bolt_xl   .fill NBOLT
bolt_xh   .fill NBOLT
bolt_yl   .fill NBOLT
bolt_yh   .fill NBOLT
bolt_vx   .fill NBOLT
bolt_vy   .fill NBOLT
bolt_dmg  .fill NBOLT
bolt_life .fill NBOLT
fx_nsave  .fill 2
fx_ncol   .fill 2
fx_n      .byte 0
fx_dt     .byte 0            ; game ticks this frame
fx_fn     .byte 0
fx_col    .byte 0
fx_row    .byte 0
fx_bits   .byte 0
fx_top    .byte 0
fx_bot    .byte 0
fx_cell   .byte 0
fx_mode   .byte 0
fx_t      .byte 0
fx_t2     .byte 0
fx_t3     .byte 0
fx_t4     .byte 0
fx_t5     .byte 0
fx_sx     .byte 0
fx_sy     .byte 0
fx_lo     .fill 256
fx_hi     .fill 256
fx_val    .fill 256
fx_clo    .fill 128
fx_chi    .fill 128
fx_cnew   .fill 128
fx_cold   .fill 128
