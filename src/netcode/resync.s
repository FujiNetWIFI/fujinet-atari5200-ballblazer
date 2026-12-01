; resync.s -- desync detection and recovery.
;
; Both consoles checksum their sim state every 64 ticks (LS_CRC_FOLD) and
; send it; the relay forwards it to the peer. The pump parks the peer's
; CRC in PEER_CK; the gate compares it with its own record for that tick.
; On a mismatch:
;   guest: asks for a push once (RESYNC) and keeps playing
;   host:  waits for a quiet moment (RS_QUIET, capped at RS_PEND_MAX
;          ticks), then holds its sim and streams it, a few chunks a frame
;          through the pump: BEGIN(R), the image, END. Then re-baselines:
;          tick := R, input rings neutral, watermark R+d-1.
; The guest holds from BEGIN (its gate drops every logic frame, and says
; so with HOLD_ACK); the pump writes each chunk straight into its RAM; END
; makes its gate re-baseline the same way. R is far enough ahead that
; every INPUT sent before the push is stale by then and dropped.
;
; STATE frame: [len][08][pos_lo][pos_hi][data...]; pos_hi = $FF marks a
; control frame: pos_lo 0 = BEGIN (payload R_lo, R_hi), 1 = END.

RS_PEND_MAX     = 240           ; ticks (4 s) to wait for a quiet moment
RS_AHEAD        = 48            ; R = T + this: past every INPUT in flight

; RS_CLR_CRC -- invalidate every record. NOT zero: a zeroed record reads as
; a real one for tick 0 with CRC 0. A tick_lo of $FF never occurs in a
; record (they are all on 64-tick boundaries).
.proc RS_CLR_CRC
        lda     #$FF
        ldx     #31
:       sta     OWN_CRC,x
        dex
        bpl     :-
        rts
.endproc

; RS_SLOT -- X = record offset for tick (A = lo, Y = hi): ((tick >> 6) & 7) * 4
.proc RS_SLOT
        sta     ZP_T1
        tya
        and     #1
        asl     a
        asl     a
        sta     ZP_T2
        lda     ZP_T1
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        ora     ZP_T2
        asl     a
        asl     a
        tax
        rts
.endproc

; RS_RECORD_CRC -- keep our (tick, CRC), the tick last, then compare it
; with the peer's if that is already here.
.proc RS_RECORD_CRC
        lda     TICK_LO
        ldy     TICK_HI
        jsr     RS_SLOT
        lda     CRC_LO
        sta     OWN_CRC+2,x
        lda     CRC_HI
        sta     OWN_CRC+3,x
        lda     TICK_HI
        sta     OWN_CRC+1,x
        lda     TICK_LO
        sta     OWN_CRC,x
        rts
.endproc

; RS_CHECK_PEER -- gate: the peer's CRC (PEER_CK, PEER_CK_NEW) against our
; record. Kept until we have one for that tick; dropped once ours is long
; past it.
.proc RS_CHECK_PEER
        lda     PEER_CK_NEW
        beq     @out
        lda     PEER_CK
        ldy     PEER_CK+1
        jsr     RS_SLOT
        lda     OWN_CRC,x
        cmp     PEER_CK
        bne     @none
        lda     OWN_CRC+1,x
        cmp     PEER_CK+1
        bne     @none
        lda     #0
        sta     PEER_CK_NEW
        lda     RESYNC_HOLD
        ora     RS_PEND
        ora     RS_PUSHING
        bne     @out            ; already recovering
        lda     OWN_CRC+2,x
        cmp     PEER_CK+2
        bne     @bad
        lda     OWN_CRC+3,x
        cmp     PEER_CK+3
        beq     @out            ; agreed
@bad:   lda     CRC_MIS
        cmp     #$FF
        beq     :+
        inc     CRC_MIS
:       lda     #1
        sta     RS_PEND
        lda     #0
        sta     RS_PTMO
        lda     NET_ROLE
        beq     @out            ; host: RS_PENDING drives the push
        lda     #1              ; guest: ask once
        sta     RS_ASK
@out:   rts
@none:  ; no record for that tick: not yet, or not any more (ours is more
        ; than 64 ticks past it -- a resync cut it)
        lda     TICK_LO
        sec
        sbc     PEER_CK
        sta     ZP_T1
        lda     TICK_HI
        sbc     PEER_CK+1
        bmi     @out            ; it is ahead of us: keep it
        bne     @drop
        lda     ZP_T1
        cmp     #$48
        bcc     @out
@drop:  lda     #0
        sta     PEER_CK_NEW
        rts
.endproc

; RS_SEND_ASK -- guest: RESYNC [3][09][tick_lo][tick_hi], once.
.proc RS_SEND_ASK
        jsr     TXQ_ROOM
        cmp     #4
        bcc     @out
        lda     #0
        sta     RS_ASK
        lda     #3
        jsr     TXQ_PUT
        lda     #FT_RESYNC
        jsr     TXQ_PUT
        lda     TICK_LO
        jsr     TXQ_PUT
        lda     TICK_HI
        jsr     TXQ_PUT
        jmp     TXQ_COMMIT
@out:   rts
.endproc

; RS_PENDING -- host, once per tick (after T++): push when quiet or capped.
.proc RS_PENDING
        lda     RS_PEND
        beq     @out
        lda     NET_ROLE
        ora     RESYNC_HOLD
        ora     RS_PUSHING
        bne     @out
        lda     RS_PTMO
        cmp     #$FF
        beq     :+
        inc     RS_PTMO
:       jsr     RS_QUIET
        beq     @tmo
        lda     #1              ; quiet: the swap should be invisible
        bne     @go
@tmo:   lda     RS_PTMO
        cmp     #RS_PEND_MAX
        bcc     @out
        lda     #2              ; gave up waiting: pushing mid-play
@go:    sta     RS_GATE
        lda     RS_PTMO
        sta     RS_WAITED
        lda     TICK_LO
        clc
        adc     #RS_AHEAD
        sta     RS_R_LO
        lda     TICK_HI
        adc     #0
        sta     RS_R_HI
        lda     #0
        sta     RS_POS_LO
        sta     RS_POS_HI
        lda     #1
        sta     RS_PUSHING
        jmp     RS_CLR_CRC
@out:   rts
.endproc

; RS_QUIET -- Z clear if now is a good moment to replace the world: no ball
; in play (title, options, before a serve, after a goal, game over) or
; paused.
.proc RS_QUIET
        lda     G_PAUSED
        bne     @yes
        lda     G_STATE
        and     #$80
        eor     #$80
        rts                     ; Z clear when bit 7 (in play) is clear
@yes:   lda     #1
        rts
.endproc

; ---------------------------------------------------------------------------
; RS_PUSH_STEP -- host, at each gate while RS_PUSHING: as many frames of
; the push as the outbound queue takes. 1 = BEGIN due, 2 = chunks, 3 = END.
.proc RS_PUSH_STEP
        lda     RS_PUSHING
        cmp     #1
        bne     @chunks
        jsr     TXQ_ROOM
        cmp     #6
        bcs     :+
        rts
:       lda     #5              ; BEGIN
        jsr     TXQ_PUT
        lda     #FT_STATE
        jsr     TXQ_PUT
        lda     #0
        jsr     TXQ_PUT
        lda     #$FF
        jsr     TXQ_PUT
        lda     RS_R_LO
        jsr     TXQ_PUT
        lda     RS_R_HI
        jsr     TXQ_PUT
        jsr     TXQ_COMMIT
        lda     #2
        sta     RS_PUSHING
@chunks:
        lda     RS_PUSHING
        cmp     #2
        bne     @end
@next:  lda     RS_POS_LO
        ldx     RS_POS_HI
        jsr     IMG_LOCATE      ; ZP_PTR, ZP_T1/T2 = left in the region
        bcs     @last           ; past the end
        lda     ZP_T2
        bne     @full
        lda     ZP_T1
        cmp     #RS_CHUNK
        bcc     @n
@full:  lda     #RS_CHUNK
@n:     sta     RS_N
        jsr     TXQ_ROOM
        sec
        sbc     #4
        bcc     @out
        cmp     RS_N
        bcc     @out            ; no room for it this frame
        lda     RS_N
        clc
        adc     #3
        jsr     TXQ_PUT
        lda     #FT_STATE
        jsr     TXQ_PUT
        lda     RS_POS_LO
        jsr     TXQ_PUT
        lda     RS_POS_HI
        jsr     TXQ_PUT
        ldy     #0
:       lda     (ZP_PTR),y
        jsr     TXQ_PUT
        iny
        cpy     RS_N
        bne     :-
        jsr     TXQ_COMMIT
        lda     RS_POS_LO
        clc
        adc     RS_N
        sta     RS_POS_LO
        bcc     @next
        inc     RS_POS_HI
        jmp     @next
@last:  lda     #3
        sta     RS_PUSHING
@end:   jsr     TXQ_ROOM
        cmp     #4
        bcc     @out
        lda     #3              ; END
        jsr     TXQ_PUT
        lda     #FT_STATE
        jsr     TXQ_PUT
        lda     #1
        jsr     TXQ_PUT
        lda     #$FF
        jsr     TXQ_PUT
        jsr     TXQ_COMMIT
        lda     #0
        sta     RS_PUSHING
        jmp     RS_REBASE
@out:   rts
.endproc

; ---------------------------------------------------------------------------
; IMG_LOCATE -- for image position A (lo) / X (hi): ZP_PTR = its address
; and ZP_T1/ZP_T2 = the bytes left in its region (C clear), or C set if it
; is past the image. Clobbers ZP_T3/ZP_T4, Y.
.proc IMG_LOCATE
        sta     ZP_T3
        stx     ZP_T4
        ldx     #0
@r:     lda     IMG_TBL+2,x
        ora     IMG_TBL+3,x
        beq     @past
        lda     ZP_T3           ; pos < count ?
        cmp     IMG_TBL+2,x
        lda     ZP_T4
        sbc     IMG_TBL+3,x
        bcc     @in
        lda     ZP_T3           ; pos -= count
        sec
        sbc     IMG_TBL+2,x
        sta     ZP_T3
        lda     ZP_T4
        sbc     IMG_TBL+3,x
        sta     ZP_T4
        txa
        clc
        adc     #4
        tax
        jmp     @r
@in:    lda     IMG_TBL,x       ; address = base + pos
        clc
        adc     ZP_T3
        sta     ZP_PTR
        lda     IMG_TBL+1,x
        adc     ZP_T4
        sta     ZP_PTR+1
        lda     IMG_TBL+2,x     ; left = count - pos
        sec
        sbc     ZP_T3
        sta     ZP_T1
        lda     IMG_TBL+3,x
        sbc     ZP_T4
        sta     ZP_T2
        clc
        rts
@past:  sec
        rts
.endproc

; IMG_FOLD -- fold the next ZP_T3/ZP_T4 bytes of the image into
; CRC_LO/HI, Fletcher style (lo += b; hi += lo), walking the regions in
; order from CK_REG (an IMG_TBL offset) / CK_OFF (16 bits into it). Stops
; at the end of the image. CK_REG = CK_OFF = 0 starts over.
.proc IMG_FOLD
        lda     ZP_T3
        sta     FOLD_N
        lda     ZP_T4
        sta     FOLD_N+1
@more:  lda     FOLD_N
        ora     FOLD_N+1
        bne     :+
        rts
:       ldx     CK_REG
        lda     IMG_TBL+2,x
        ora     IMG_TBL+3,x
        bne     :+
        rts                     ; past the end
:       lda     IMG_TBL+2,x     ; left = count - off
        sec
        sbc     CK_OFF
        sta     ZP_T1
        lda     IMG_TBL+3,x
        sbc     CK_OFF+1
        sta     ZP_T2
        lda     IMG_TBL,x       ; ptr = base + off
        clc
        adc     CK_OFF
        sta     ZP_PTR
        lda     IMG_TBL+1,x
        adc     CK_OFF+1
        sta     ZP_PTR+1
        ; n = min(left, budget, 255)
        lda     ZP_T2
        beq     :+
        lda     #255
        bne     @lb
:       lda     ZP_T1
@lb:    ldx     FOLD_N+1
        bne     :+
        cmp     FOLD_N
        bcc     :+
        lda     FOLD_N
:       sta     ZP_T1           ; n (>= 1)
        ldy     #0
        lda     CRC_HI
        sta     ZP_T3
        lda     CRC_LO
        clc
@b:     adc     (ZP_PTR),y
        tax
        adc     ZP_T3
        sta     ZP_T3
        txa
        iny
        cpy     ZP_T1
        bne     @b
        sta     CRC_LO
        lda     ZP_T3
        sta     CRC_HI
        lda     CK_OFF          ; off += n
        clc
        adc     ZP_T1
        sta     CK_OFF
        bcc     :+
        inc     CK_OFF+1
:       lda     FOLD_N          ; budget -= n
        sec
        sbc     ZP_T1
        sta     FOLD_N
        bcs     :+
        dec     FOLD_N+1
:       ldx     CK_REG          ; the region done?
        lda     CK_OFF
        cmp     IMG_TBL+2,x
        bne     @again
        lda     CK_OFF+1
        cmp     IMG_TBL+3,x
        bne     @again
        lda     #0
        sta     CK_OFF
        sta     CK_OFF+1
        txa
        clc
        adc     #4
        sta     CK_REG
@again: jmp     @more
.endproc

; ---------------------------------------------------------------------------
; RS_ON_STATE -- the pump: a STATE frame in FRMBUF. C set: not now, leave
; it (and everything after it) in the stream for the next frame.
.proc RS_ON_STATE
        lda     NET_ROLE
        bne     :+
        jmp     @bad            ; the host never takes one
:       lda     FRMBUF+3
        cmp     #$FF
        beq     @ctl
        ; Data is only legitimate inside a hold a BEGIN opened. Outside one
        ; a "STATE" frame is a misparse, and its position would aim a write
        ; anywhere.
        lda     RESYNC_HOLD
        beq     @bad
        lda     HOLD_ACK        ; the gate has not frozen the sim yet
        bne     :+
        sec
        rts
:       lda     FRMBUF
        sec
        sbc     #3
        beq     @bad
        bcc     @bad
        sta     RS_N
        lda     FRMBUF+2
        ldx     FRMBUF+3
        jsr     IMG_LOCATE
        bcs     @bad            ; past the image
        lda     ZP_T2           ; n <= left in this region
        bne     @inb
        lda     ZP_T1
        cmp     RS_N
        bcc     @bad
@inb:   ldy     #0
:       lda     FRMBUF+4,y
        sta     (ZP_PTR),y
        iny
        cpy     RS_N
        bne     :-
        clc
        rts
@ctl:   lda     FRMBUF+2
        bne     @endf
        lda     FRMBUF
        cmp     #5
        bcc     @bad
        lda     FRMBUF+4        ; BEGIN
        sta     RS_R_LO
        lda     FRMBUF+5
        sta     RS_R_HI
        lda     #0
        sta     HOLD_ACK
        lda     #1
        sta     RESYNC_HOLD
        lda     #0
        sta     RS_TO_LO
        sta     RS_TO_HI
        clc
        rts
@endf:  cmp     #1
        bne     @ok
        lda     RESYNC_HOLD
        beq     @ok             ; no hold open: not our END
        lda     #1
        sta     RS_ENDP
        sec                     ; and nothing more until the gate rebases
        rts
@bad:   lda     DIAG_REJ        ; a misframed stream got this far
        cmp     #$FF
        beq     @ok
        inc     DIAG_REJ
@ok:    clc
        rts
.endproc

; ---------------------------------------------------------------------------
; RS_REBASE -- gate (host after its push, guest after END): tick := R,
; neutral rings, watermark R+d-1. The pump is held off meanwhile: it must
; not drop an INPUT into a ring this is resetting.
.proc RS_REBASE
        inc     PUMP_BUSY
        lda     HUD_RSY
        cmp     #$FF
        beq     :+
        inc     HUD_RSY
:       lda     #0
        sta     RS_PEND
        sta     RS_PTMO
        sta     POST_PEND
        sta     CAP_DONE
        sta     RS_ASK
        sta     PEER_CK_NEW
        ldx     #RING_N*REC_LEN-1
:       lda     NEUTRAL,x
        sta     RMT_RING,x
        dex
        bpl     :-
        ldx     #16*REC_LEN-1
:       lda     NEUTRAL,x
        sta     LOC_RING,x
        dex
        bpl     :-
        lda     RS_R_LO
        sta     TICK_LO
        lda     RS_R_HI
        sta     TICK_HI
        ; watermark = R + d - 1
        lda     RS_R_LO
        clc
        adc     NET_DELAY
        sta     ZP_T1
        lda     RS_R_HI
        adc     #0
        sta     ZP_T2
        lda     ZP_T1
        sec
        sbc     #1
        sta     RMT_WM_LO
        lda     ZP_T2
        sbc     #0
        sta     RMT_WM_HI
        jsr     RS_CLR_CRC
        lda     #$FF            ; a CRC folded across the rebase is void
        sta     CK_NEXT
        sta     LS_WAIT0+1
        lda     #0
        sta     RESYNC_HOLD
        sta     HOLD_ACK
        sta     RS_ENDP
        dec     PUMP_BUSY
        rts
.endproc
