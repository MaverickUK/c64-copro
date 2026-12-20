; sound.asm - SID music and sound effects, run from the 50 Hz interrupt.
;
; Voices 1 and 2 play the music (bass and lead, from sound.inc). Voice 3
; plays the effects. The game asks for an effect by writing its number to
; sfx_req; the interrupt starts it unless a more important one is playing.

SID       = $d400
mus_p     = $60              ; zero page: music data pointer (interrupt only)
STEP      = 7                ; ticks per music step (16th note, about 107 bpm)
GATE_TICK = 5                ; gate off on this tick before a new note

SFX_SHOT  = 1
SFX_EMPTY = 2
SFX_ZAP   = 3
SFX_HURT  = 4
SFX_DIE   = 5
SFX_DOOR  = 6
SFX_PICK  = 7
SFX_EXIT  = 8
SFX_CRASH = 9                ; a cyborg powering down as it falls

sound_init
        ldx #$18
        lda #0
-       sta SID,x
        dex
        bpl -
        sta sfx_req
        sta sfx_left
        sta sfx_pcur
        sta mus_tick
        lda #$08             ; pulse widths: 50% for voice 3, the lead sweeps
        sta SID+$11
        sta SID+$0a
        lda #$09             ; bass: short attack, sustained
        sta SID+$05
        lda #$a9
        sta SID+$06
        lda #$1a             ; lead: softer attack, a little release
        sta SID+$0c
        lda #$8a
        sta SID+$0d
        lda #$0f             ; full volume, no filter
        sta SID+$18
        ldx #1
-       lda mus_start_lo,x
        sta mus_lo,x
        lda mus_start_hi,x
        sta mus_hi,x
        dex
        bpl -
        rts

; Once per tick, from the interrupt. Uses A, X, Y.
sound_tick
        lda mus_tick
        bne mt_gate
        ldx #1               ; a new step for both music voices
mt_voice
        jsr mus_read
        cmp #$ff             ; end of the tune: back to the start
        bne +
        lda mus_start_lo,x
        sta mus_lo,x
        lda mus_start_hi,x
        sta mus_hi,x
        jsr mus_read
+       jsr mus_next
        ldy vbase,x
        cmp #0               ; hold: keep the note sounding
        beq mt_vnext
        cmp #$80             ; rest: gate off
        bne +
        lda mus_wave,x
        sta SID+4,y
        jmp mt_vnext
+       sty t_sid
        tay
        lda freq_lo,y
        pha
        lda freq_hi,y
        ldy t_sid
        sta SID+1,y
        pla
        sta SID,y
        lda mus_wave,x       ; gate off and on: start the envelope again
        sta SID+4,y
        ora #1
        sta SID+4,y
mt_vnext
        dex
        bpl mt_voice
        jmp mt_count

mt_gate cmp #GATE_TICK       ; let a note go just before the next one
        bne mt_count
        ldx #1
-       jsr mus_read
        beq +                ; next step holds: keep the gate on
        ldy vbase,x
        lda mus_wave,x
        sta SID+4,y
+       dex
        bpl -

mt_count
        inc mus_tick
        lda mus_tick
        cmp #STEP
        bcc +
        lda #0
        sta mus_tick
+       lda pw_lead          ; the lead's pulse width sweeps up and down
        clc
        adc #24
        sta pw_lead
        sta SID+$09
        bcc +
        lda SID_pwh
        clc
        adc #1
        and #$07
        ora #$02
        sta SID_pwh
        sta SID+$0a
+
        ; effects on voice 3
        ldx sfx_req
        beq fx_run
        lda #0
        sta sfx_req
        lda sfx_prio,x       ; less important than the one playing: drop it
        cmp sfx_pcur
        bcc fx_run
        sta sfx_pcur
        stx sfx_cur
        lda sfx_len,x
        sta sfx_left
        lda sfx_freq,x
        sta sfx_f
        sta SID+$0f
        lda #0
        sta SID+$0e
        lda sfx_ad,x
        sta SID+$13
        lda sfx_sr,x
        sta SID+$14
        lda sfx_wave,x
        and #$fe
        sta SID+$12
        lda sfx_wave,x
        sta SID+$12
        rts
fx_run  lda sfx_left
        beq fx_done
        ldx sfx_cur
        dec sfx_left
        bne +
        lda sfx_wave,x       ; over: gate off, the release finishes it
        and #$fe
        sta SID+$12
        lda #0
        sta sfx_pcur
        rts
+       lda sfx_f            ; slide the pitch
        clc
        adc sfx_slide,x
        sta sfx_f
        sta SID+$0f
fx_done rts

; A = the byte at voice X's position (Z set for "hold").
mus_read
        lda mus_lo,x
        sta mus_p
        lda mus_hi,x
        sta mus_p+1
        ldy #0
        lda (mus_p),y
        rts

mus_next
        inc mus_lo,x
        bne +
        inc mus_hi,x
+       rts

vbase     .byte 0, 7
mus_wave  .byte $20, $40     ; bass sawtooth, lead pulse (gate bit clear)
mus_start_lo .byte <mus_bass, <mus_lead
mus_start_hi .byte >mus_bass, >mus_lead

;                 -    shot empty zap  hurt die  door pick exit crash
sfx_wave  .byte 0,   $81, $41, $21, $81, $81, $41, $41, $21, $41
sfx_ad    .byte 0,   $08, $00, $07, $0a, $0c, $4a, $06, $0c, $09
sfx_sr    .byte 0,   $00, $00, $00, $00, $00, $00, $00, $00, $00
sfx_freq  .byte 0,   $28, $30, $48, $0a, $18, $05, $20, $10, $38
sfx_slide .char 0,    -2,   0,  -5,   0,  -1,   0,   8,   2,  -2
sfx_len   .byte 0,     6,   2,   9,   8,  20,  30,   6,  40,  26
sfx_prio  .byte 0,     3,   1,   2,   4,   5,   1,   3,   6,   5

sfx_req   .byte 0            ; written by the game: effect wanted
sfx_cur   .byte 0
sfx_left  .byte 0            ; ticks until the gate goes off
sfx_pcur  .byte 0            ; priority of the one playing (0: none)
sfx_f     .byte 0
mus_tick  .byte 0
mus_lo    .byte 0, 0
mus_hi    .byte 0, 0
pw_lead   .byte 0
SID_pwh   .byte 8
t_sid     .byte 0
