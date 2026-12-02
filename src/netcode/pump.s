; pump.s -- the in-game network pump: one mailbox step a frame, from the
; VBI stub (bank.s), never waiting.
;
; A round is WRITE (whatever the gate queued, if anything), STATUS, READ
; (what STATUS said is there, as much as the stream ring has room for).
; Each frame the pump looks at the transaction in flight: not done, come
; back next frame; done, take the result and launch the next one at once.
; Frames are extracted from the stream as soon as they are complete and
; dispatched here; anything the gate must act on between ticks is left in
; a flag or a slot it reads (INPUT: ring slot first, watermark after).
;
; It runs inside an NMI, in the middle of anything: it saves the zero page
; and scratch it borrows, and leaves the outbound queue's producer side and
; the sim to the gate.

PUMP_IDLE       = 0
PUMP_WRITE      = 1
PUMP_STATUS     = 2
PUMP_READ       = 3
PUMP_WMAX       = 48            ; bytes per WRITE
PUMP_RMAX       = 48            ; bytes per READ

        .segment "PUMP"

.proc PUMP_STEP
        lda     NET_MODE
        cmp     #1
        bne     @ret
        lda     NET_ACTIVE
        beq     @ret
        lda     NET_DROPPED
        bne     @ret
        ldx     #3              ; borrow ZP_T1..T4 and ZP_PTR
:       lda     ZP_T1,x
        sta     PSAVE,x
        dex
        bpl     :-
        lda     ZP_PTR
        sta     PSAVE+4
        lda     ZP_PTR+1
        sta     PSAVE+5
        jsr     @step
        jsr     PUMP_PARSE
        ldx     #3
:       lda     PSAVE,x
        sta     ZP_T1,x
        dex
        bpl     :-
        lda     PSAVE+4
        sta     ZP_PTR
        lda     PSAVE+5
        sta     ZP_PTR+1
@ret:   rts
@step:  lda     PUMP_ST
        bne     :+
        jmp     ::PUMP_NEXT
:
        jsr     MB_POLL
        bcs     @done
        lda     PUMP_PN         ; (telemetry: steps it takes)
        cmp     #$FF
        beq     :+
        inc     PUMP_PN
:       ; still out: give up on it after PUMP_TMO frames
        lda     NET_FRAMES
        sec
        sbc     PUMP_T0
        tax
        lda     NET_FRAMES+1
        sbc     PUMP_T0+1
        bne     @tmo
        cpx     #<PUMP_TMO
        bcc     @out
@tmo:   lda     DIAG_TMO
        cmp     #$FF
        beq     :+
        inc     DIAG_TMO
:       jmp     ::PUMP_NEXT     ; a WRITE that timed out is sent again
@out:   rts
@done:  jsr     TM_DONE
        lda     PUMP_ST
        cmp     #PUMP_WRITE
        beq     @wdone
        cmp     #PUMP_STATUS
        beq     @sdone
        ; ---- READ: into the stream ring
        jsr     NET_GOT
        ldx     NGOT
        bne     :+
        jmp     ::PUMP_NEXT
:       ldy     #0
        ldx     RX_WR
:       lda     FN_RPLY,y
        sta     RXACC,x
        inx
        txa
        and     #$3F
        tax
        iny
        cpy     NGOT
        bne     :-
        stx     RX_WR
        jmp     ::PUMP_NEXT
@wdone: lda     MB_OK
        beq     @again          ; failed: the same bytes go again
        lda     TXQ_RD
        clc
        adc     PUMP_N
        and     #$3F
        sta     TXQ_RD
        jmp     ::PUMP_STAT      ; a WRITE is always followed by a STATUS:
                                ;   the gate queues every tick, and reading
                                ;   must not starve
@again: jmp     ::PUMP_NEXT
@sdone: jsr     NET_AVAIL
        lda     NAVAIL_HI
        bne     @cap
        lda     NAVAIL_LO
        beq     @again
        cmp     #PUMP_RMAX
        bcc     @rd
@cap:   lda     #PUMP_RMAX
@rd:    sta     NREQ
        ; no more than the ring has room for: 63 - buffered. Frames are at
        ; most 28 bytes, so a full ring always holds a complete one.
        lda     RX_WR
        sec
        sbc     RX_RD
        and     #$3F
        eor     #$3F
        beq     @again
        cmp     NREQ
        bcs     :+
        sta     NREQ
:       jsr     NETQ_READ
        lda     #PUMP_READ
        jmp     PUMP_GO
.endproc

; PUMP_NEXT -- launch the next transaction: a WRITE when the gate has
; queued anything, a STATUS otherwise.
.proc PUMP_NEXT
        lda     TXQ_WR
        sec
        sbc     TXQ_RD
        and     #$3F
        beq     @status
        cmp     #PUMP_WMAX
        bcc     :+
        lda     #PUMP_WMAX
:       sta     PUMP_N
        sta     NREQ
        jsr     NETQ_WRITE
        ldx     TXQ_RD
        lda     PUMP_N
        sta     ZP_T1
:       lda     TXQ,x
        jsr     MB_TXA
        inx
        txa
        and     #$3F
        tax
        dec     ZP_T1
        bne     :-
        lda     #PUMP_WRITE
        jmp     PUMP_GO
@status:
        jmp     PUMP_STAT
.endproc

; PUMP_STAT -- launch a STATUS.
.proc PUMP_STAT
        jsr     NETQ_STATUS
        lda     #PUMP_STATUS
        ; fall through
.endproc

; PUMP_GO -- launch what is built; A = the state to wait in.
.proc PUMP_GO
        sta     PUMP_ST
        lda     #0
        sta     PUMP_PN
        jsr     MB_LAUNCH
        lda     NET_FRAMES
        sta     PUMP_T0
        lda     NET_FRAMES+1
        sta     PUMP_T0+1
        rts
.endproc

; ---------------------------------------------------------------------------
; PUMP_PARSE -- extract and dispatch every complete frame. A handler that
; returns C set leaves its frame (and all after it) for the next frame.
.proc PUMP_PARSE
@parse: lda     RX_WR
        sec
        sbc     RX_RD
        and     #$3F
        bne     :+
        jmp     @done
:
        sta     ZP_T1           ; buffered
        lda     PSKIP           ; draining a frame we do not want?
        beq     @hdr
        cmp     ZP_T1
        bcc     :+
        lda     ZP_T1           ; all that is buffered of it, for now
:       sta     ZP_T2
        lda     RX_RD
        clc
        adc     ZP_T2
        and     #$3F
        sta     RX_RD
        lda     PSKIP
        sec
        sbc     ZP_T2
        sta     PSKIP
        jmp     @parse
@hdr:   lda     ZP_T1
        cmp     #2
        bcs     :+
        jmp     @done
:
        ; ---- framing check. A bare length-prefixed stream: one byte lost
        ; or doubled misframes everything after it. Validate (type, len)
        ; against what the server can emit; on a mismatch drop one byte and
        ; rescan until the stream re-aligns.
        ldx     RX_RD
        lda     RXACC,x
        sta     ZP_T2           ; len (type + payload)
        inx
        txa
        and     #$3F
        tax
        lda     RXACC,x         ; type
        cmp     #$10
        bcs     @slip
        tay
        lda     GLEN_MIN,y
        bne     @want
        ; a session frame still in the stream (a LOBBY answering a LIST
        ; sent just before START): valid, unwanted, and maybe larger than
        ; the ring -- drain it as it comes
        lda     SKIP_MIN,y
        beq     @slip           ; a type that never arrives at all
        cmp     ZP_T2
        beq     @skok
        bcs     @slip           ; len below its minimum
@skok:  lda     ZP_T2
        cmp     SKIP_MAX,y
        beq     @skset
        bcs     @slip           ; len above its maximum
@skset: ldx     ZP_T2
        inx                     ; len + 1 bytes, the length byte too
        stx     PSKIP
        jmp     @parse
@want:  cmp     ZP_T2
        beq     :+
        bcs     @slip           ; len below this type's minimum
:       lda     ZP_T2
        cmp     GLEN_MAX,y
        beq     :+
        bcs     @slip           ; len above this type's maximum
:       lda     ZP_T2           ; complete? need len + 1 bytes
        cmp     ZP_T1
        bcs     @done
        ldx     RX_RD
        ldy     #0
:       lda     RXACC,x
        sta     FRMBUF,y
        inx
        txa
        and     #$3F
        tax
        iny
        cpy     ZP_T2
        bcc     :-
        beq     :-
        stx     PT1             ; where the next frame starts
        jsr     PUMP_FRAME
        bcs     @done           ; not now: it stays
        lda     PT1
        sta     RX_RD
        jmp     @parse
@slip:  lda     RX_RD
        clc
        adc     #1
        and     #$3F
        sta     RX_RD
        lda     DIAG_SLIP
        cmp     #$FF
        bne     :+
        jmp     @parse
:
        inc     DIAG_SLIP
        jmp     @parse
@done:  rts
.endproc

; PUMP_FRAME -- dispatch FRMBUF = [len][type][payload]. C set: not now.
.proc PUMP_FRAME
        lda     RS_ENDP         ; END is in: nothing until the gate rebases
        beq     :+
        sec
        rts
:       lda     FRMBUF+1
        cmp     #FT_INPUT
        beq     @input
        cmp     #FT_CRC
        beq     @crc
        cmp     #FT_STATE
        bne     :+
        jmp     RS_ON_STATE
:       cmp     #FT_RESYNC
        beq     @req
        cmp     #FT_PEER_LEFT
        bne     :+
        jmp     @pl
:       cmp     #FT_PONG
        bne     :+
        jmp     TM_PONG
:       clc                     ; and friends
        rts
@input: ; tick_lo tick_hi rec[3]. The watermark only moves forward: stale
        ; frames (pre-resync leftovers, duplicates) are dropped.
        lda     FRMBUF+2
        sec
        sbc     RMT_WM_LO
        sta     ZP_T1
        lda     FRMBUF+3
        sbc     RMT_WM_HI
        bmi     @ok             ; behind the watermark
        bne     @new
        lda     ZP_T1
        beq     @ok             ; equal: a duplicate
@new:   lda     FRMBUF+2
        and     #RING_N-1
        jsr     MUL3
        tax
        lda     FRMBUF+4
        sta     RMT_RING,x
        lda     FRMBUF+5
        sta     RMT_RING+1,x
        lda     FRMBUF+6
        sta     RMT_RING+2,x
        lda     FRMBUF+3        ; the watermark last, high byte first: the
        sta     RMT_WM_HI       ;   gate reads only the low one
        lda     FRMBUF+2
        sta     RMT_WM_LO
@ok:    clc
        rts
@crc:   ; tick lo/hi, crc lo/hi into the gate's slot, when it is free
        lda     PEER_CK_NEW
        beq     :+
        sec
        rts
:       lda     FRMBUF+2
        sta     PEER_CK
        lda     FRMBUF+3
        sta     PEER_CK+1
        lda     FRMBUF+4
        sta     PEER_CK+2
        lda     FRMBUF+5
        sta     PEER_CK+3
        lda     #1
        sta     PEER_CK_NEW
        clc
        rts
@req:   ; the guest asks for a push (host only)
        lda     NET_ROLE
        bne     @ok
        lda     RESYNC_HOLD
        ora     RS_PEND
        ora     RS_PUSHING
        bne     @ok
        lda     #0
        sta     RS_PTMO
        lda     #1
        sta     RS_PEND
        clc
        rts
@pl:    lda     #1
        sta     PEER_WHY        ; the server saw the peer go, cleanly
        sta     NET_DROPPED
        clc
        rts
.endproc

        .segment "RODATA"
; In-match inbound frame length bounds (len = type + payload), by type; 0 =
; never inbound in a match. INPUT 7, CRC 5, STATE 3 (END) / 5 (BEGIN) / up
; to RS_CHUNK + 3, RESYNC 3, PEER_LEFT 1, PONG 1.
GLEN_MIN:
        .byte   0, 0, 0, 0, 0, 0, 7, 5, 3, 3, 0, 1, 0, 1, 0, 0
GLEN_MAX:
        .byte   0, 0, 0, 0, 0, 0, 7, 5, RS_CHUNK+3, 3, 0, 1, 0, 1, 0, 0
; Session frames that can still be in the stream when a match begins, to
; be drained: LOBBY 2-74, START 13.
SKIP_MIN:
        .byte   0, 0, 0, 2, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
SKIP_MAX:
        .byte   0, 0, 0, 74, 0, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

; ---------------------------------------------------------------------------
        .segment "CODE"

; The outbound queue, the gate's side. A frame is put byte by byte and
; becomes visible to the pump only at TXQ_COMMIT.

; TXQ_ROOM -- A = free bytes (63 at most).
.proc TXQ_ROOM
        lda     TXQ_WR
        sec
        sbc     TXQ_RD
        and     #$3F
        eor     #$3F
        rts
.endproc

; TXQ_PUT -- stage A. Keeps X, Y.
.proc TXQ_PUT
        stx     TXQ_SX
        ldx     TXQ_PW
        sta     TXQ,x
        inx
        txa
        and     #$3F
        sta     TXQ_PW
        ldx     TXQ_SX
        rts
.endproc

; TXQ_COMMIT -- the staged bytes go.
.proc TXQ_COMMIT
        lda     TXQ_PW
        sta     TXQ_WR
        rts
.endproc

; TM_DONE -- the pump saw a transaction finish (telemetry). Keeps nothing
; but X and Y.
.proc TM_DONE
        lda     TM_TX
        cmp     #$FF
        beq     :+
        inc     TM_TX
:       lda     PUMP_PN
        bne     :+
        lda     TM_FAST
        cmp     #$FF
        beq     @out
        inc     TM_FAST
        rts
:       cmp     TM_SMAX
        bcc     @out
        sta     TM_SMAX
@out:   rts
.endproc

; TM_PONG -- the relay answered: the telemetry PING's round trip. C clear.
.proc TM_PONG
        lda     PING_OUT
        beq     @out
        lda     NET_FRAMES
        sec
        sbc     PING_T0
        sta     TM_RTT
        lda     #0
        sta     PING_OUT
@out:   clc
        rts
.endproc
