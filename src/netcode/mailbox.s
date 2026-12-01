; mailbox.s -- FujiBus transactions through the 5200 cartridge mailbox, and
; the N: (TCP) and appkey calls built on them.
;
; The 5200 edge has no R/W line, so the console never writes to the cart:
; every byte it sends rides in the ADDRESS of a read. lda FN_RSEL+n selects
; register n, lda FN_RDAT+v writes v to it, lda FN_TX+b appends b to the TX
; stream. A transaction: DEVICE, CMD, NPARAM, rewind the TX stream, append
; each parameter as {size, value bytes LE} then the payload, then launch by
; writing SEQ = ACKSEQ + 1 (never 0, and never from a counter of ours: a
; console reset does not reset the cart). The cart publishes ACKSEQ last,
; after the reply is in place at $B000.
;
; Two ways to wait: MB_GO spins until the reply (the session, on its own
; screen), MB_LAUNCH / MB_POLL let the in-game pump take one step a frame.
;
; This is the only code that reads $B500-$B7FF (segment MBOX;
; tools/checkrom.py fails the build if anything else does). Every hotspot
; read is lda abs or lda abs,Y from a page-aligned base, and no two reads in
; a row hit the same address.

        .segment "MBOX"

; MB_W -- register X := A. Clobbers Y.
.proc MB_W
        tay
        lda     FN_RSEL,x
        lda     FN_RDAT,y
        rts
.endproc

; MB_TXA -- append A to the TX stream. Clobbers Y; keeps X.
.proc MB_TXA
        tay
        lda     FN_TX,y
        rts
.endproc

; MB_BEGIN -- A = device, X = command, Y = parameter count. Keeps nothing.
.proc MB_BEGIN
        sty     ZP_T4
        stx     ZP_T3
        ldx     #FR_DEV
        jsr     MB_W
        lda     ZP_T3
        ldx     #FR_CMD
        jsr     MB_W
        lda     ZP_T4
        ldx     #FR_NPAR
        jsr     MB_W
        lda     #0
        ldx     #FR_DRST        ; rewind last: parameters may follow at once
        jmp     MB_W
.endproc

; MB_LAUNCH -- start the transaction built so far: SEQ = ACKSEQ + 1.
.proc MB_LAUNCH
        lda     FN_ACKS
        clc
        adc     #1
        bne     :+
        lda     #1
:       sta     MB_SEQ
        ldx     #FR_SEQ
        jsr     MB_W
        lda     HUD_POLL
        cmp     #$FF
        beq     :+
        inc     HUD_POLL
:       rts
.endproc

        .segment "PUMP"

; MB_POLL -- C set when the launched transaction is done; then MB_OK = 1 on
; an ACK, else 0 with MB_ERR = the cart's error (DIAG_ERR counts it).
.proc MB_POLL
        lda     FN_ACKS
        cmp     MB_SEQ
        beq     :+
        clc
        rts
:       jsr     MB_RESULT
        sec
        rts
.endproc

; MB_RESULT -- the reply is in: MB_OK from the cart's status.
.proc MB_RESULT
        lda     FN_ERR
        bne     @err
        lda     FN_RCMD
        cmp     #$06
        beq     @ok
        lda     #$90            ; NAK: the SIO "device error"
@err:   sta     MB_ERR
        lda     DIAG_ERR
        cmp     #$FF
        beq     @fail
        inc     DIAG_ERR
@fail:  lda     #0
        sta     MB_OK
        rts
@ok:    lda     #1
        sta     MB_OK
        rts
.endproc

; MB_P1 -- append a one-byte parameter, value A.
.proc MB_P1
        pha
        lda     #1
        jsr     MB_TXA
        pla
        jmp     MB_TXA
.endproc

; MB_P2 -- append a two-byte parameter, A = low, X = high.
.proc MB_P2
        pha
        lda     #2
        jsr     MB_TXA
        pla
        jsr     MB_TXA
        txa
        jmp     MB_TXA
.endproc

; ---------------------------------------------------------------- N:
; The requests, built but not launched.

; NETQ_STATUS -- bytes waiting on N1. The reply is avail_lo, avail_hi,
; connected, error; error != 1 is a failure too (NET_AVAIL).
.proc NETQ_STATUS
        lda     #FNDEV_N1
        ldx     #NETCMD_STATUS
        ldy     #2
        jsr     MB_BEGIN
        lda     #0
        jsr     MB_P1
        lda     #0
        jmp     MB_P1
.endproc

; NET_AVAIL -- after a STATUS: NAVAIL_LO/HI (0 on any failure).
.proc NET_AVAIL
        lda     MB_OK
        beq     @fail
        lda     FN_RPLY+3
        cmp     #1
        bne     @fail
        lda     FN_RPLY
        sta     NAVAIL_LO
        lda     FN_RPLY+1
        sta     NAVAIL_HI
        rts
@fail:  lda     #0
        sta     NAVAIL_LO
        sta     NAVAIL_HI
        rts
.endproc

; NETQ_READ -- read NREQ bytes into the reply window. Never ask for more
; than STATUS said is there: a short read is an error-and-timeout on this
; firmware, not a short read.
.proc NETQ_READ
        lda     #FNDEV_N1
        ldx     #NETCMD_READ
        ldy     #1
        jsr     MB_BEGIN
        lda     NREQ
        ldx     #0
        jmp     MB_P2
.endproc

; NET_GOT -- after a READ: NGOT = how many came (never more than NREQ).
.proc NET_GOT
        lda     MB_OK
        beq     @fail
        lda     FN_RXHI
        bne     @cap
        lda     FN_RXLO
        cmp     NREQ
        bcc     @st
@cap:   lda     NREQ
@st:    sta     NGOT
        rts
@fail:  lda     #0
        sta     NGOT
        rts
.endproc

; NETQ_WRITE -- a WRITE of NREQ bytes; the caller appends them (MB_TXA).
.proc NETQ_WRITE
        lda     #FNDEV_N1
        ldx     #NETCMD_WRITE
        ldy     #1
        jsr     MB_BEGIN
        lda     NREQ
        ldx     #0
        jmp     MB_P2
.endproc

        .segment "SESCODE"

; ---------------------------------------------------------------- waiting
; MB_GO -- launch and wait up to MB_TMO_LO/HI frames (the session: the BIOS
; VBI runs RTCLOK). Returns MB_OK = 1 and Z clear on an ACK; MB_OK = 0 and
; Z set otherwise, MB_ERR = the cart's error (0 on our own timeout). A poll
; count stands in for a frame should the VBI ever be off (64K polls, about
; 45 frames, count as one).
.proc MB_GO
        jsr     MB_LAUNCH
        lda     B_RTCLOKL
        sta     MB_T0
        ldx     #0
        ldy     #0
@w:     lda     FN_ACKS
        cmp     MB_SEQ
        beq     @got
        lda     B_RTCLOKL
        cmp     MB_T0
        bne     @frame
        dex
        bne     @w
        dey
        bne     @w
@frame: lda     B_RTCLOKL
        sta     MB_T0
        lda     MB_ABORT        ; the session: * gives up on the network
        beq     :+
        lda     SES_KEY
        cmp     #BK_STAR
        beq     @tmo
:       lda     MB_TMO_LO
        bne     :+
        dec     MB_TMO_HI
:       dec     MB_TMO_LO
        lda     MB_TMO_LO
        ora     MB_TMO_HI
        bne     @w
@tmo:   ; timed out. The cart may still finish the request after we walk
        ; away -- a READ we gave up on can swallow bytes -- so count it.
        lda     #0
        sta     MB_ERR
        sta     MB_OK
        lda     DIAG_TMO
        cmp     #$FF
        beq     :+
        inc     DIAG_TMO
:       lda     #0
        rts
@got:   jsr     MB_RESULT
        lda     MB_OK
        rts
.endproc

; MB_FAST / MB_SLOW -- set the timeout for the next MB_GO.
.proc MB_FAST
        lda     #<MB_TMO_FAST
        sta     MB_TMO_LO
        lda     #>MB_TMO_FAST
        sta     MB_TMO_HI
        rts
.endproc

.proc MB_SLOW
        lda     #<MB_TMO_OPEN
        sta     MB_TMO_LO
        lda     #>MB_TMO_OPEN
        sta     MB_TMO_HI
        rts
.endproc

; MB_MAGIC -- Z clear (A=1) if the cartridge answers 'F','N'.
.proc MB_MAGIC
        lda     FN_MAG0
        cmp     #'F'
        bne     @no
        lda     FN_MAG1
        cmp     #'N'
        bne     @no
        lda     #1
        rts
@no:    lda     #0
        rts
.endproc

; NET_STATUS / NET_READ / NET_WRITE -- the session's waiting versions.
.proc NET_STATUS
        jsr     NETQ_STATUS
        jsr     MB_FAST
        jsr     MB_GO
        jmp     NET_AVAIL
.endproc

.proc NET_READ
        jsr     NETQ_READ
        jsr     MB_FAST
        jsr     MB_GO
        jmp     NET_GOT
.endproc

; NET_WRITE -- send X bytes from TXBUF.
.proc NET_WRITE
        stx     NREQ
        jsr     NETQ_WRITE
        ldx     #0
:       lda     TXBUF,x
        jsr     MB_TXA
        inx
        cpx     NREQ
        bne     :-
        jsr     MB_FAST
        jmp     MB_GO
.endproc

; NET_OPEN -- open N1 on SRV_BUF (SES_GETSERVER), read-write, no
; translation.
.proc NET_OPEN
        lda     #FNDEV_N1
        ldx     #NETCMD_OPEN
        ldy     #2
        jsr     MB_BEGIN
        lda     #OPEN_MODE_RW
        jsr     MB_P1
        lda     #0
        jsr     MB_P1
        ldx     #0
@spec:  lda     SRV_BUF,x
        beq     :+
        jsr     MB_TXA
        inx
        bne     @spec
:       jsr     MB_SLOW
        jmp     MB_GO
.endproc

; NET_CLOSE -- the FujiNet keeps N: sockets open across a console reset, so
; the session closes before it opens.
.proc NET_CLOSE
        lda     #FNDEV_N1
        ldx     #NETCMD_CLOSE
        ldy     #0
        jsr     MB_BEGIN
        jsr     MB_SLOW
        jmp     MB_GO
.endproc

; ---------------------------------------------------------------- appkeys
; AK_OPEN -- open appkey creator 1 / app 1 / key A for reading. The payload
; is six bytes: creator lo/hi, app, key, mode, and a reserved sixth byte the
; firmware waits for.
.proc AK_OPEN
        pha
        lda     #FNDEV_FUJI
        ldx     #CMD_OPEN_APPKEY
        ldy     #0
        jsr     MB_BEGIN
        lda     #1
        jsr     MB_TXA          ; creator lo
        lda     #0
        jsr     MB_TXA          ; creator hi
        lda     #1
        jsr     MB_TXA          ; app
        pla
        jsr     MB_TXA          ; key
        lda     #0
        jsr     MB_TXA          ; mode: read
        lda     #0
        jsr     MB_TXA          ; reserved
        jsr     MB_FAST
        jmp     MB_GO
.endproc

; AK_READ -- the value lands in the reply window as a 2-byte LE length and
; the data.
.proc AK_READ
        lda     #FNDEV_FUJI
        ldx     #CMD_READ_APPKEY
        ldy     #0
        jsr     MB_BEGIN
        jsr     MB_FAST
        jmp     MB_GO
.endproc

.proc AK_CLOSE
        lda     #FNDEV_FUJI
        ldx     #CMD_CLOSE_APPKEY
        ldy     #0
        jsr     MB_BEGIN
        jsr     MB_FAST
        jmp     MB_GO
.endproc
