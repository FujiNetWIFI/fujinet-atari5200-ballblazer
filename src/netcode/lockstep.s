; lockstep.s -- delay-based input lockstep for Ballblazer.
;
; The sim clock: one tick is one logic frame ($4CD6), which the game runs
; from its VBI (or, when the renderer holds the lock, from the main thread
; right after). Its first instruction is a JSR to T_GATE (boot.s), which
; far-calls NET_GATE here:
;
;   epilogue  tick T-1's: fold a CRC slice, every 64th tick record and send
;             the CRC, T++, the host's resync push when one is due
;   capture   local input -> LOC_RING[T+d], INPUT(T+d) queued for the pump
;   gate      the peer's input for T here? If not, the frame is DROPPED the
;             way the game drops one that overran: nothing of the sim moves,
;             the renderer keeps drawing, and the next VBI tries again. The
;             gate never waits.
;   feed      both seats' records into the game's input "registers" (SYN_*:
;             its own input routines read them, patched), the match rules,
;             and the view-facing commit the DLIs used to make
;
; The network itself is the VBI stub's job (pump.s), one mailbox step per
; frame; the gate only reads what it has parsed.
;
; Seats: host = the waiting player = seat 0 = P0 (controller 1, top view).

LS_TIMEOUT      = 10*60         ; frames without the peer's input: lost
RS_HOLD_TMO     = 20*60         ; frames held for a resync: lost
FACE_LAG        = 3             ; ticks from the logic's turn to its new
                                ;   facing: stock commits 0-2 frames after
                                ;   (2 the most often), seen at the next tick

        .segment "CODE"

; ---------------------------------------------------------------------------
; NET_GATE -- C set: run tick T now. C clear: drop this logic frame.
.proc NET_GATE
        lda     ZP_PTR
        sta     ZPSAVE
        lda     ZP_PTR+1
        sta     ZPSAVE+1
        ldx     #3              ; and the scratch: a VBI can land in the
:       lda     ZP_T1,x         ;   pump's step after the game's VBI body
        sta     GSAVE,x         ;   and run a logic frame -- this gate --
        dex                     ;   in the middle of the pump's parse
        bpl     :-
        inc     GATE_N
        lda     POST_PEND
        beq     @top
        jsr     LS_CRC_FOLD
.if ::TRACE
        jsr     LS_TRACE
.endif
        jsr     LS_POST
@top:   lda     NET_DROPPED
        beq     :+
        jmp     LS_GONE
:       lda     RS_ENDP         ; END landed (guest): rebase now, between
        beq     :+              ;   ticks
        jsr     RS_REBASE
:       lda     RS_PUSHING      ; host: streaming a push, the sim held
        beq     :+
        jsr     RS_PUSH_STEP
        jmp     @skip
:       lda     RESYNC_HOLD     ; guest: frozen until END
        beq     :+
        lda     #1
        sta     HOLD_ACK        ; the pump may write the sim now
        jsr     LS_HOLD_STEP
        jmp     @skip
:       lda     NET_MODE
        cmp     #1
        bne     :+
        jsr     RS_CHECK_PEER   ; the peer's CRC, if the pump has one
        lda     RS_ASK          ; guest: ask the host for a push, once
        beq     :+
        jsr     RS_SEND_ASK
:       lda     CAP_DONE
        bne     :+
        jsr     LS_CAPTURE
        lda     CAP_DONE
        beq     @skip           ; no room on the wire yet: try next frame
:
.if ::STALL_N > 0
        jsr     LS_STALL        ; det B: dropped frames now and then
        bcs     @skip
.endif
        lda     NET_MODE
        cmp     #1
        bne     @feed
        ; ---- the peer's input for T: WM - T >= 0 (8 bits: the pump only
        ; ever moves the watermark a few ticks ahead of us)
        lda     RMT_WM_LO
        sec
        sbc     TICK_LO
        jsr     TM_LEAD         ; (telemetry; keeps A, N from A)
        bpl     @run
        jsr     LS_WAITING      ; may never return (LS_GONE)
        jmp     @skip
@run:   cmp     #16
        bcc     :+
        lda     #15
:       sta     HUD_LEAD
        lda     #$FF
        sta     LS_WAIT0+1      ; not waiting
@feed:  jsr     LS_FEED
        lda     TICK_LO
        sta     FED_LO
        lda     TICK_HI
        sta     FED_HI
        lda     #1
        sta     POST_PEND
.if ::JITTER
        jsr     LS_JITTER
.endif
        jsr     @zp
        sec
        rts
@skip:  lda     HUD_STL
        cmp     #$FF
        beq     :+
        inc     HUD_STL
:       jsr     @zp
        clc
        rts
@zp:    lda     ZPSAVE
        sta     ZP_PTR
        lda     ZPSAVE+1
        sta     ZP_PTR+1
        ldx     #3
:       lda     GSAVE,x
        sta     ZP_T1,x
        dex
        bpl     :-
        rts
.endproc

; LS_WAITING -- the gate found no input from the peer for T. Count the wait
; in frames; give up after LS_TIMEOUT.
.proc LS_WAITING
        jsr     LS_NOW          ; ZP_T1/ZP_T2 = NET_FRAMES
        lda     LS_WAIT0+1
        cmp     #$FF
        bne     :+
        lda     ZP_T1           ; the first frame of this wait
        sta     LS_WAIT0
        lda     ZP_T2
        sta     LS_WAIT0+1
        rts
:       lda     ZP_T1
        sec
        sbc     LS_WAIT0
        sta     ZP_T1
        lda     ZP_T2
        sbc     LS_WAIT0+1
        cmp     #>LS_TIMEOUT
        bcc     @out
        bne     @lost
        lda     ZP_T1
        cmp     #<LS_TIMEOUT
        bcc     @out
@lost:  lda     #0
        sta     PEER_WHY        ; we timed out, no clean goodbye
        lda     #1
        sta     NET_DROPPED
        jmp     LS_GONE
@out:   rts
.endproc

; LS_NOW -- ZP_T1/ZP_T2 = NET_FRAMES, tear-safe (the VBI stub moves it).
.proc LS_NOW
:       lda     NET_FRAMES+1
        sta     ZP_T2
        lda     NET_FRAMES
        sta     ZP_T1
        lda     NET_FRAMES+1
        cmp     ZP_T2
        bne     :-
        rts
.endproc

; ---------------------------------------------------------------------------
; LS_START -- arm the engine at tick 0, after the game's RAM clear (which
; took our buffers with it). NMIs are off.
; Everything in RT and the tails reads 0 here (the clear).
.proc LS_START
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
        lda     #0
        sta     TICK_LO
        sta     TICK_HI
        sta     NET_DROPPED
        sta     PEER_SCR
        sta     RESYNC_HOLD
        sta     RS_PEND
        sta     HUD_STL
        sta     HUD_HLD
        sta     HUD_RSY
        sta     CRC_MIS
        sta     PUMP_ST
        sta     PUMP_BUSY
        lda     #$FF
        sta     CK_NEXT
        sta     LS_WAIT0+1
        sta     FACE_PEND0      ; $FF: take the game's own facing at tick 0
        sta     FACE_PEND1
        jsr     LS_NEUTRAL_SYN
        lda     NET_DELAY
        sec
        sbc     #1
        sta     RMT_WM_LO       ; ticks 0..d-1 are known: neutral
        lda     #0
        sbc     #0
        sta     RMT_WM_HI       ; d = 0 (local): WM = -1
        jsr     RS_CLR_CRC
        ; the sim's RANDOM from the server's seed: both consoles run the
        ; same sequence, a new one every match (never 0: xorshift sticks)
        lda     SEED_LO
        sta     RNG_LO
        lda     SEED_HI
        sta     RNG_HI
        ora     RNG_LO
        bne     :+
        lda     #$A5
        sta     RNG_LO
:       lda     #0
        sta     RNDVAL
        ; fuzz streams, per side, so a rig is reproducible
        lda     #$34
        ldx     #$12
        ldy     NET_ROLE
        beq     :+
        lda     #$78
        ldx     #$56
:       sta     FUZ_LO
        stx     FUZ_HI
        lda     #$78
        sta     FUZ2_LO
        lda     #$56
        sta     FUZ2_HI
        lda     #$E1
        sta     JIT_LO
        lda     #$AC
        sta     JIT_HI
        lda     #0
        sta     STALL_CNT
        sta     PING_OUT
        sta     TM_RTT
        jsr     TM_OPEN
        ldx     #5
:       lda     NEUTRAL,x
        sta     FUZ_CUR,x
        dex
        bpl     :-
        lda     #1
        sta     NET_ACTIVE
        rts
.endproc

; LS_NEUTRAL_SYN -- the input registers as an idle controller reads.
.proc LS_NEUTRAL_SYN
        lda     #$C0            ; IRQST: no key, no top button
        sta     SYN_IRQST
        lda     #0
        sta     SYN_KBCODE
        lda     #POT_MID
        sta     SYN_POT
        sta     SYN_POT+1
        sta     SYN_POT+2
        sta     SYN_POT+3
        lda     #1              ; TRIG: 1 = up
        sta     SYN_TRIG
        sta     SYN_TRIG+1
        rts
.endproc

        .segment "RODATA"
; A neutral record for every slot: pots centred, no buttons, no key.
NEUTRAL:
        .repeat RING_N
        .byte   POT_MID, POT_MID, $00
        .endrepeat
        .segment "CODE"

; ---------------------------------------------------------------------------
; LS_CAPTURE -- this console's input for tick T+d into LOC_RING, and out on
; the wire (net) or into the other seat's ring (SOLO). Sets CAP_DONE, or
; leaves it clear when the wire has no room yet (the gate drops the frame
; and comes back).
.proc LS_CAPTURE
        lda     NET_MODE
        bne     :+
        lda     #1              ; local: the feed reads the ports live
        sta     CAP_DONE
        rts
:       cmp     #1
        bne     :+
        jsr     TXQ_ROOM        ; INPUT is 8 bytes; never half a frame
        cmp     #8
        bcs     :+
        rts
:       lda     TICK_LO
        clc
        adc     NET_DELAY
        sta     CAP_LO
        lda     TICK_HI
        adc     #0
        sta     CAP_HI
        lda     CAP_LO
        and     #15
        jsr     MUL3
        tax                     ; X = local slot
.if ::FUZZ
        ldy     #0              ; our stream
        lda     NET_ROLE
        jsr     LS_FUZZ
        lda     FUZ_CUR
        sta     LOC_RING,x
        lda     FUZ_CUR+1
        sta     LOC_RING+1,x
        lda     FUZ_CUR+2
        sta     LOC_RING+2,x
        jsr     LS_PORT1        ; keep the latches moving all the same
.else
        jsr     LS_PORT1        ; A = buttons, ZP_T1/T2 = pots
        sta     LOC_RING+2,x
        lda     ZP_T1
        sta     LOC_RING,x
        lda     ZP_T2
        sta     LOC_RING+1,x
.endif
        lda     #1
        sta     CAP_DONE
        lda     NET_MODE
        cmp     #2
        beq     @solo
        ; INPUT: [7][06][tick_lo][tick_hi][potX][potY][btn][0]
        lda     #7
        jsr     TXQ_PUT
        lda     #FT_INPUT
        jsr     TXQ_PUT
        lda     CAP_LO
        jsr     TXQ_PUT
        lda     CAP_HI
        jsr     TXQ_PUT
        lda     LOC_RING,x
        jsr     TXQ_PUT
        lda     LOC_RING+1,x
        jsr     TXQ_PUT
        lda     LOC_RING+2,x
        jsr     TXQ_PUT
        lda     #0
        jsr     TXQ_PUT
        jmp     TXQ_COMMIT
@solo:  ; the other seat: controller 2, or the second fuzz stream
        lda     CAP_LO
        and     #RING_N-1
        jsr     MUL3
        tax
.if ::FUZZ
        ldy     #3
        lda     #1
        jsr     LS_FUZZ
        lda     FUZ_CUR+3
        sta     RMT_RING,x
        lda     FUZ_CUR+4
        sta     RMT_RING+1,x
        lda     FUZ_CUR+5
        sta     RMT_RING+2,x
.else
        lda     POKEY_POT0+2
        sta     RMT_RING,x
        lda     POKEY_POT0+3
        sta     RMT_RING+1,x
        lda     GTIA_TRIG0+1
        cmp     #1
        lda     #0
        rol     a
        eor     #1
        sta     RMT_RING+2,x
.endif
        lda     CAP_LO
        sta     RMT_WM_LO
        lda     CAP_HI
        sta     RMT_WM_HI
        rts
.endproc

; LS_PORT1 -- controller 1 as a record: ZP_T1/ZP_T2 = pots, A = buttons.
; Reads and re-arms POKEY's key and top-button latches and keeps the keypad
; on controller 1 (a match has no controller 2). Keeps X.
.proc LS_PORT1
        lda     POKEY_POT0
        sta     ZP_T1
        lda     POKEY_POT0+1
        sta     ZP_T2
        lda     #0
        sta     ZP_T3
        lda     GTIA_TRIG0
        bne     :+
        lda     #BTN_TRIG
        sta     ZP_T3
:       lda     POKEY_IRQST
        bmi     :+
        pha
        lda     ZP_T3
        ora     #BTN_TOP
        sta     ZP_T3
        pla
:       asl     a
        bmi     @nokey
        lda     POKEY_KBCODE
        and     #$1E
        asl     a
        asl     a               ; code << 3, from (KBCODE & $1E) << 2
        ora     #BTN_KEY
        ora     ZP_T3
        sta     ZP_T3
@nokey: lda     #0              ; re-arm the latches, as the game did
        sta     POKEY_IRQEN
        lda     #$C0
        sta     POKEY_IRQEN
        lda     #$04
        sta     GTIA_CONSOL
        lda     ZP_T3
        rts
.endproc

; MUL3 -- A = A * 3 (A < 86). Keeps X, Y.
.proc MUL3
        sta     ZP_T4
        asl     a
        clc
        adc     ZP_T4
        rts
.endproc

; ---------------------------------------------------------------------------
; LS_FEED -- tick T's two records into the game.
.proc LS_FEED
        lda     NET_MODE
        bne     @rings
        jmp     LS_FEED_LOCAL
@rings: lda     TICK_LO
        and     #15
        jsr     MUL3
        tax
        ldy     #0
        lda     NET_ROLE
        beq     :+
        ldy     #3              ; guest: ours is seat 1
:       lda     LOC_RING,x
        sta     SEATREC,y
        lda     LOC_RING+1,x
        sta     SEATREC+1,y
        lda     LOC_RING+2,x
        sta     SEATREC+2,y
        lda     TICK_LO
        and     #RING_N-1
        jsr     MUL3
        tax
        tya
        eor     #3
        tay
        lda     RMT_RING,x
        sta     SEATREC,y
        lda     RMT_RING+1,x
        sta     SEATREC+1,y
        lda     RMT_RING+2,x
        sta     SEATREC+2,y
        ; ---- the match rules, on the wire values, the same on both sides:
        ; the guest's keys count only for PAUSE; nobody starts the demo (0)
        ; or moves the options cursor off the game length (*)
        ldx     #0
@rule:  lda     SEATREC+2,x
        and     #BTN_KEY
        beq     @rnext
        lda     SEATREC+2,x
        lsr     a
        lsr     a
        lsr     a
        and     #$0F
        cmp     #KC_ZERO
        beq     @drop
        cmp     #KC_STAR
        beq     @drop
        cpx     #0
        beq     @rnext
        cmp     #KC_PAUSE
        beq     @rnext
@drop:  lda     SEATREC+2,x
        and     #BTN_TRIG|BTN_TOP
        sta     SEATREC+2,x
@rnext: inx
        inx
        inx
        cpx     #6
        bne     @rule
        ; ---- pots and bottom buttons: every frame, both controllers
        lda     SEATREC
        sta     SYN_POT
        lda     SEATREC+1
        sta     SYN_POT+1
        lda     SEATREC+3
        sta     SYN_POT+2
        lda     SEATREC+4
        sta     SYN_POT+3
        lda     SEATREC+2
        and     #BTN_TRIG
        eor     #BTN_TRIG       ; TRIG: 0 = pressed
        sta     SYN_TRIG
        lda     SEATREC+5
        and     #BTN_TRIG
        eor     #BTN_TRIG
        sta     SYN_TRIG+1
        ; ---- keypad and top button: the game reads one controller a frame,
        ; the one its CONSOL shadow selected last frame ($C4 bit 0)
        ldx     #0
        lda     G_KEYSEL
        and     #1
        beq     :+
        ldx     #3
:       lda     #$C0
        sta     ZP_T1
        lda     SEATREC+2,x
        and     #BTN_TOP
        beq     :+
        lda     ZP_T1
        and     #$7F
        sta     ZP_T1
:       lda     SEATREC+2,x
        and     #BTN_KEY
        beq     :+
        lda     ZP_T1
        and     #$BF
        sta     ZP_T1
        lda     SEATREC+2,x
        lsr     a
        lsr     a
        and     #$1E            ; KBCODE: the code in bits 1-4
        sta     SYN_KBCODE
:       lda     ZP_T1
        sta     SYN_IRQST
        ; ---- droids off, the cursor on the game length
        lda     #0
        sta     G_DROID0
        sta     G_DROID1
        lda     #CURSOR_MINUTES
        sta     G_CURSOR
        jmp     LS_FACE
.endproc

; LS_FEED_LOCAL -- the stock game on one console: both controllers, live,
; read the way its own routines did, the keypad multiplexed as it was.
.proc LS_FEED_LOCAL
        ldx     #3
:       lda     POKEY_POT0,x
        sta     SYN_POT,x
        dex
        bpl     :-
        lda     GTIA_TRIG0
        sta     SYN_TRIG
        lda     GTIA_TRIG0+1
        sta     SYN_TRIG+1
        lda     POKEY_IRQST
        sta     SYN_IRQST
        lda     POKEY_KBCODE
        sta     SYN_KBCODE
        lda     #0
        sta     POKEY_IRQEN
        lda     #$C0
        sta     POKEY_IRQEN
        lda     G_KEYSEL        ; the controller the game reads next frame
        and     #1
        eor     #1
        ora     #$04
        sta     GTIA_CONSOL
        ; fall through
.endproc

; LS_FACE -- the view facing the logic steers by (SIM_FACE0/1), committed
; FACE_LAG ticks after the logic asks for a new one ($11/$25), with the
; "view changed" count $B7 the logic turns into a whoosh. Stock had the
; DLIs do this when a render flipped: a time no two consoles agree on.
.proc LS_FACE
        ldx     #0
        jsr     @one
        ldx     #1
@one:   lda     FACE_PEND0,x
        cmp     #$FF            ; tick 0: the game's own
        bne     :+
        lda     G_FACE0_TAB,x
        tay
        lda     $0000,y
        ldy     SIM_FACE_TAB,x
        sta     $0000,y
        lda     #0
        sta     FACE_PEND0,x
        rts
:       ldy     WANT_TAB,x
        lda     $0000,y
        ldy     SIM_FACE_TAB,x
        cmp     $0000,y
        bne     @diff
        lda     #0
        sta     FACE_PEND0,x
        rts
@diff:  inc     FACE_PEND0,x
        lda     FACE_PEND0,x
        cmp     #FACE_LAG
        bcc     @out
        ldy     WANT_TAB,x
        lda     $0000,y
        ldy     SIM_FACE_TAB,x
        sta     $0000,y
        lda     #0
        sta     FACE_PEND0,x
        dec     G_VIEWCHG
@out:   rts
.endproc

        .segment "RODATA"
WANT_TAB:       .byte   G_FACEWANT0, G_FACEWANT1
SIM_FACE_TAB:   .byte   SIM_FACE0, SIM_FACE1
G_FACE0_TAB:    .byte   $0C, $20        ; what the DLIs keep for the renderer
        .segment "CODE"

; ---------------------------------------------------------------------------
; LS_HOLD_STEP -- guest, resync hold: count the frames; give up after
; RS_HOLD_TMO. The pump writes the chunks; RS_ENDP ends it.
.proc LS_HOLD_STEP
        lda     HUD_HLD
        cmp     #$FF
        beq     :+
        inc     HUD_HLD
:       inc     RS_TO_LO
        bne     :+
        inc     RS_TO_HI
:       lda     RS_TO_HI
        cmp     #>RS_HOLD_TMO
        bcc     @out
        lda     RS_TO_LO
        cmp     #<RS_HOLD_TMO
        bcc     @out
        lda     #0
        sta     PEER_WHY
        sta     RESYNC_HOLD
        lda     #1
        sta     NET_DROPPED
@out:   rts
.endproc

; ---------------------------------------------------------------------------
; LS_POST -- the epilogue of tick T, at the next gate.
.proc LS_POST
        lda     #0
        sta     POST_PEND
        sta     CAP_DONE
        lda     TICK_LO
        and     #$3F
        bne     @nocrc
        lda     CK_NEXT
        cmp     #CK_DONE
        bne     @nocrc          ; void: a resync cut this one short
        lda     #$FF
        sta     CK_NEXT
        jsr     RS_RECORD_CRC
        lda     NET_MODE
        cmp     #1
        bne     @nocrc
        jsr     TXQ_ROOM
        cmp     #6
        bcc     @nocrc          ; no room: the relay goes without this one
        lda     #5
        jsr     TXQ_PUT
        lda     #FT_CRC
        jsr     TXQ_PUT
        lda     TICK_LO
        jsr     TXQ_PUT
        lda     TICK_HI
        jsr     TXQ_PUT
        lda     CRC_LO
        jsr     TXQ_PUT
        lda     CRC_HI
        jsr     TXQ_PUT
        jsr     TXQ_COMMIT
@nocrc: lda     NET_MODE
        cmp     #1
        bne     @inc
        lda     TICK_LO         ; the telemetry, every 128 ticks, off the
        and     #$7F            ;   CRC's ticks
        cmp     #$20
        bne     @inc
        jsr     TM_SEND
@inc:   inc     TICK_LO
        bne     :+
        inc     TICK_HI
:       lda     NET_MODE
        cmp     #1
        bne     :+
        jmp     RS_PENDING
:       rts
.endproc

; ---------------------------------------------------------------------------
; Telemetry. Every 128 ticks each console sends the relay a PING whose
; payload says how the link is doing; any relay answers it with a PONG
; (timed here), bb-relay also logs it. Nothing in it touches the sim.
;   [B1] tick(2) NET_FRAMES(2) lead_min lead_max rtt tx fast worst
;        probe_min probe_avg probe_max tmo slip
; The relay turns successive ones into ticks/s and dropped frames.

; TM_LEAD -- A = RMT_WM - T at the gate (signed): widen this window's
; range. Keeps A; N and Z from it on the way out.
.proc TM_LEAD
        sta     ZP_T3
        sec
        sbc     TM_LMIN
        bvc     :+
        eor     #$80
:       bpl     :+              ; A >= min
        lda     ZP_T3
        sta     TM_LMIN
:       lda     ZP_T3
        sec
        sbc     TM_LMAX
        bvc     :+
        eor     #$80
:       bmi     :+              ; A < max
        lda     ZP_T3
        sta     TM_LMAX
:       lda     ZP_T3
        rts
.endproc

; TM_SEND -- queue the report and open the next window. Room for an INPUT
; stays: without it the report waits for the next window.
.proc TM_SEND
        jsr     TXQ_ROOM
        cmp     #TM_LEN+1+8
        bcs     :+
        rts
:       jsr     LS_NOW          ; ZP_T1/ZP_T2 = NET_FRAMES
        lda     #TM_LEN
        jsr     TXQ_PUT
        lda     #FT_PING
        jsr     TXQ_PUT
        lda     #TM_MAGIC
        jsr     TXQ_PUT
        lda     TICK_LO
        jsr     TXQ_PUT
        lda     TICK_HI
        jsr     TXQ_PUT
        lda     ZP_T1
        jsr     TXQ_PUT
        lda     ZP_T2
        jsr     TXQ_PUT
        ldx     #0
:       lda     TM_LMIN,x       ; lead min, max, then rtt, tx, fast, worst
        jsr     TXQ_PUT         ;   (keeps X)
        inx
        cpx     #6
        bne     :-
        lda     PRB_MIN
        jsr     TXQ_PUT
        lda     PRB_AVG
        jsr     TXQ_PUT
        lda     PRB_MAX
        jsr     TXQ_PUT
        lda     DIAG_TMO
        jsr     TXQ_PUT
        lda     DIAG_SLIP
        jsr     TXQ_PUT
        jsr     TXQ_COMMIT
        lda     ZP_T1
        sta     PING_T0
        lda     #1
        sta     PING_OUT
        ; fall through: the next window
.endproc

; TM_OPEN -- a new report window.
.proc TM_OPEN
        lda     #$7F
        sta     TM_LMIN
        lda     #$80
        sta     TM_LMAX
        lda     #0
        sta     TM_TX
        sta     TM_FAST
        sta     TM_SMAX
        rts
.endproc

; ---------------------------------------------------------------------------
; LS_CRC_FOLD -- at the gate, after tick T's logic and before its epilogue:
; nothing the sim owns moves now. The CRC for every 64th tick is folded
; over CK_SLICES gates, CK_STEP bytes of the image each (T & $3F = $21..$3F
; then $00), so no frame pays for all of it; both consoles fold the same
; bytes at the same ticks. A resync can land mid-fold; CK_NEXT then voids
; that CRC. 32 slices, not 16: a slice's gate starts the logic later in
; the visible frame, where the DLIs slow it, and with 16 the frames around
; the CRC's tick overran now and then (the game then drops one).
CK_SLICES = 32
CK_DONE   = CK_SLICES
.proc LS_CRC_FOLD
        lda     TICK_LO
        clc
        adc     #CK_SLICES-1
        and     #$3F
        cmp     #CK_SLICES
        bcs     @out
        tax                     ; the slice: 0..CK_SLICES-1
        bne     :+
        lda     #0
        sta     CRC_LO
        sta     CRC_HI
        sta     CK_NEXT
        sta     CK_REG
        sta     CK_OFF
        sta     CK_OFF+1
:       cpx     CK_NEXT
        bne     @out
        lda     #<CK_STEP
        sta     ZP_T3
        lda     #>CK_STEP
        sta     ZP_T4
        jsr     IMG_FOLD
        inc     CK_NEXT
@out:   rts
.endproc

.if ::TRACE
; LS_TRACE -- TRACE builds: every tick's whole-state checksum, for the det
; gate's Lua tap (TRACE_TICK_HI is written last).
.proc LS_TRACE
        lda     CRC_LO
        pha
        lda     CRC_HI
        pha
        lda     CK_REG
        pha
        lda     CK_OFF
        pha
        lda     CK_OFF+1
        pha
        lda     #0
        sta     CRC_LO
        sta     CRC_HI
        sta     CK_REG
        sta     CK_OFF
        sta     CK_OFF+1
        lda     #<IMG_TOTAL
        sta     ZP_T3
        lda     #>IMG_TOTAL
        sta     ZP_T4
        jsr     IMG_FOLD
        lda     CRC_LO
        sta     TRACE_LO
        lda     CRC_HI
        sta     TRACE_HI
        lda     TICK_LO
        sta     TRACE_TICK_LO
        lda     TICK_HI
        sta     TRACE_TICK_HI
        pla
        sta     CK_OFF+1
        pla
        sta     CK_OFF
        pla
        sta     CK_REG
        pla
        sta     CRC_HI
        pla
        sta     CRC_LO
        rts
.endproc
.endif

; ---------------------------------------------------------------------------
.if ::FUZZ
FUZZ_FROM       = 400           ; the scripted start ends here

; LS_FUZZ -- A = seat, Y = FUZ_CUR offset (0 our stream, 3 the SOLO peer's):
; that seat's record for tick CAP. Before FUZZ_FROM a script plays the
; title and options (FZ_TAB); then each seat gets a new random stick every
; 8 ticks, the bottom button often, the top button now and then, and a key
; every ~2 s (digits mostly; PAUSE rarely, and its own release). Keeps X.
.proc LS_FUZZ
        sta     ZP_T3
        stx     ZP_T4
        lda     CAP_LO
        cmp     #<FUZZ_FROM
        lda     CAP_HI
        sbc     #>FUZZ_FROM
        bcs     @fuzz
        ; scripted: FZ_TAB entries of seat, from, to, button byte
        lda     #0
        sta     FUZ_CUR+2,y
        lda     #POT_MID
        sta     FUZ_CUR,y
        sta     FUZ_CUR+1,y
        ldx     #0
@e:     lda     FZ_TAB,x
        bpl     :+
        jmp     @out
:       cmp     ZP_T3
        bne     @next
        lda     CAP_LO
        cmp     FZ_TAB+1,x
        lda     CAP_HI
        sbc     FZ_TAB+2,x
        bcc     @next
        lda     CAP_LO
        cmp     FZ_TAB+3,x
        lda     CAP_HI
        sbc     FZ_TAB+4,x
        bcs     @next
        lda     FZ_TAB+5,x
        sta     FUZ_CUR+2,y
@next:  txa
        clc
        adc     #6
        tax
        jmp     @e
@fuzz:  ldx     #0              ; FUZ_LO/HI for Y = 0
        cpy     #0
        beq     :+
        ldx     #2              ; FUZ2_LO/HI for Y = 3
:       jsr     xorshift
        sta     ZP_T1
        lda     CAP_LO
        and     #7
        bne     @hold
        lda     ZP_T1
        cmp     #$E5
        bcc     :+
        lda     #POT_MID
:       sta     FUZ_CUR,y       ; new stick: half the time straight ahead
        jsr     xorshift        ;   (a random walk never scores)
        bpl     :+
        lda     #$10
        bne     :++
:       cmp     #$E5
        bcc     :+
        lda     #POT_MID
:       sta     FUZ_CUR+1,y
@hold:  ; bottom button: down 3 ticks in 8
        jsr     xorshift
        and     #7
        cmp     #3
        lda     #0
        rol     a
        eor     #1
        sta     ZP_T2
        jsr     xorshift
        and     #$3F
        bne     :+
        lda     ZP_T2
        ora     #BTN_TOP
        sta     ZP_T2
:       ; a key now and then, held 6 ticks, from a table of 8 windows of
        ; 128 ticks (PAUSE comes twice in a row: paused, then not)
        lda     CAP_LO
        and     #$7F
        cmp     #6
        bcs     @nokey
        lda     CAP_LO
        asl     a               ; C = tick bit 7
        lda     CAP_HI
        rol     a
        and     #7
        tax
        lda     FZ_KEYS,x
        asl     a
        asl     a
        asl     a
        ora     #BTN_KEY
        ora     ZP_T2
        sta     ZP_T2
@nokey: lda     ZP_T2
        sta     FUZ_CUR+2,y
@out:   ldx     ZP_T4
        rts
; xorshift16 (7, 9, 8) on FUZ_LO+X / FUZ_HI+X; A = the new high byte
xorshift:
        lda     FUZ_HI,x
        lsr     a
        lda     FUZ_LO,x
        ror     a
        eor     FUZ_HI,x
        sta     FUZ_HI,x
        ror     a
        eor     FUZ_LO,x
        sta     FUZ_LO,x
        eor     FUZ_HI,x
        sta     FUZ_HI,x
        rts
.endproc

        .segment "RODATA"
.ifdef QUICKGAME
; seat, from, to (ticks), buttons. The full-game rig: the host's # (options),
; seven more (game length 3 -> 1 minute), the guest's * and # (dropped),
; then START.
FZ_TAB:
        .byte   0
        .word   100, 106
        .byte   BTN_KEY | (KC_HASH << 3)
        .repeat 7, I
        .byte   0
        .word   130+I*30, 136+I*30
        .byte   BTN_KEY | (KC_HASH << 3)
        .endrepeat
        .byte   1
        .word   340, 346
        .byte   BTN_KEY | (KC_STAR << 3)
        .byte   1
        .word   360, 366
        .byte   BTN_KEY | (KC_HASH << 3)
        .byte   0
        .word   380, 386
        .byte   BTN_KEY | (KC_START << 3)
        .byte   $FF
.else
; seat, from, to (ticks), buttons. The title: the host's # (options), its #
; again (game length 4), the guest's * (dropped), then START.
FZ_TAB:
        .byte   0
        .word   100, 106
        .byte   BTN_KEY | (KC_HASH << 3)
        .byte   0
        .word   150, 156
        .byte   BTN_KEY | (KC_HASH << 3)
        .byte   1
        .word   200, 206
        .byte   BTN_KEY | (KC_STAR << 3)
        .byte   0
        .word   300, 306
        .byte   BTN_KEY | (KC_START << 3)
        .byte   $FF
.endif
; the key windows, (tick >> 7) & 7: digits (nothing in play), and PAUSE
; twice in a row
FZ_KEYS:
        .byte   $05, $09, $0D, KC_PAUSE, KC_PAUSE, $0A, $0E, $06
        .segment "CODE"
.endif

.if ::JITTER
; LS_JITTER -- det B: hold the logic back 0-31 x ~1300 cycles (up to most
; of a frame), a different amount every tick, so it runs at a different
; place in the frame, overruns, and moves the renderer around it.
.proc LS_JITTER
        lda     JIT_HI
        lsr     a
        lda     JIT_LO
        ror     a
        eor     JIT_HI
        sta     JIT_HI
        ror     a
        eor     JIT_LO
        sta     JIT_LO
        eor     JIT_HI
        sta     JIT_HI
        and     #$1F
        tay
        beq     @out
@o:     ldx     #0
@i:     dex
        bne     @i
        dey
        bne     @o
@out:   rts
.endproc
.endif

.if ::STALL_N > 0
; LS_STALL -- det B: drop STALL_N logic frames in a row once every 64 ticks
; (C set: drop this one).
.proc LS_STALL
        lda     TICK_LO
        and     #$3F
        cmp     #$20
        bne     @clr
        lda     STALL_CNT
        cmp     #STALL_N
        bcs     @no
        inc     STALL_CNT
        sec
        rts
@clr:   lda     #0
        sta     STALL_CNT
@no:    clc
        rts
.endproc
.endif

; ---------------------------------------------------------------------------
; LS_GONE -- the peer is gone (PEER_WHY says how). The sim cannot advance
; without the peer's input, so this never returns: the game's interrupts
; and sound off, our own screen with the opponent's name and the four
; field-diagnostic counters, and a spin until the keypad's RESET. We may be
; inside the game's VBI: the stack starts over.
.proc LS_GONE
        sei
        ldx     #$FF
        txs
        lda     #0
        sta     ANTIC_NMIEN
        lda     #1
        sta     PEER_SCR
        lda     #CUR_N          ; N for good: the screens live here
        sta     CUR_BANK
        lda     BIOS_VBI
        sta     VVBLKI
        lda     BIOS_VBI+1
        sta     VVBLKI+1
        jsr     UI_INIT
        lda     PEER_WHY
        beq     @lost
        lda     #<STR_GONE
        ldx     #>STR_GONE
        jmp     @say
@lost:  lda     #<STR_LOST
        ldx     #>STR_LOST
@say:   ldy     #6
        jsr     UI_CENTRE
        lda     #<OPP_NAME
        ldx     #>OPP_NAME
        ldy     #9
        jsr     UI_CENTRE
        lda     #<STR_RESET
        ldx     #>STR_RESET
        ldy     #13
        jsr     UI_CENTRE
        lda     #<STR_DIAG
        ldx     #>STR_DIAG
        ldy     #18
        jsr     UI_CENTRE
        lda     #19
        sta     UI_ROW
        lda     #13
        sta     UI_COL
        lda     DIAG_SLIP
        jsr     UI_HEX2
        lda     #18
        sta     UI_COL
        lda     DIAG_REJ
        jsr     UI_HEX2
        lda     #22
        sta     UI_COL
        lda     DIAG_TMO
        jsr     UI_HEX2
        lda     #26
        sta     UI_COL
        lda     DIAG_ERR
        jsr     UI_HEX2
@spin:  lda     #0              ; no attract-mode dimming while it waits
        sta     B_ATRACT
        lda     SES_KEY
        cmp     #BK_RESET
        bne     @spin
        jmp     NET_COLD
.endproc
