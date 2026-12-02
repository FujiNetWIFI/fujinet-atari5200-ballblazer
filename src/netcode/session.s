; session.s -- pre-game netplay session: FujiNet check, Lobby-username
; appkey, server connect, HELLO, the list of waiting players, START. Runs
; from NET_BOOT (bank N) after the intro and before the game's cold start,
; on our own screen. Leaves NET_MODE = 1 (a match is armed) or 0 (no
; FujiNet, no server, or the player chose a local game: the stock game on
; one console).
;
; Its pump waits on each transaction (the BIOS VBI runs); the in-game one
; is pump.s. After START it stops reading: the peer's first INPUT frames
; wait in the FujiNet until the game is running, since the game's init
; clears every buffer they could land in.

.ifndef GUEST_SEED
GUEST_SEED = 0
.endif
.ifndef GAME_APPKEY
GAME_APPKEY = 43                ; the Lobby room's appkey (0x2B)
.endif

ROW_TITLE       = 2
ROW_NAME        = 5
ROW_STAT        = 7
ROW_PROMPT      = 9
ROW_LIST        = 11            ; 8 entries from here
ROW_NOTE        = 21

SES_LIST_FR     = 120           ; LIST every ~2 s
SES_HOLD_FR     = 180           ; matched screen: ~3 s, pumping

        .segment "SESCODE"

; ---------------------------------------------------------------------------
.proc SES_MAIN
        jsr     UI_INIT
        jsr     ses_title
        lda     #1
        sta     SES_STATE
        ; ---- a FujiNet? give the cart a couple of seconds to come up
        ldx     #120
:       jsr     MB_MAGIC
        bne     @fn
        jsr     UI_WAITVBL
        dex
        bne     :-
        lda     #<STR_NOFN
        ldx     #>STR_NOFN
        jmp     ses_local_msg
@fn:    lda     #2
        sta     SES_STATE
        lda     #1
        sta     MB_ABORT
        lda     #<STR_STAR
        ldx     #>STR_STAR
        ldy     #ROW_NOTE
        jsr     ses_note
        jsr     SES_GETNAME
        ; a FujiNet with no ESP32 behind it answers every transaction with
        ; an error: the cart paints its link state with each reply
        lda     FN_STATUS
        and     #1
        bne     :+
        lda     #<STR_NOLINK
        ldx     #>STR_NOLINK
        jmp     ses_local_msg
:       lda     SES_KEY
        cmp     #BK_STAR
        bne     :+
        jmp     ses_local
:       jsr     SES_GETSERVER
        lda     #4
        sta     ZP_T1
        lda     #<STR_NAME
        ldx     #>STR_NAME
        ldy     #ROW_NAME
        jsr     UI_PRINT
        lda     #<NAME_BUF
        ldx     #>NAME_BUF
        jsr     UI_PUTS
        lda     #4
        sta     ZP_T1
        lda     #<STR_CONN
        ldx     #>STR_CONN
        ldy     #ROW_STAT
        jsr     UI_PRINT
        ; ---- server: close first, the FujiNet keeps N: open across a reset
        jsr     NET_CLOSE
        jsr     NET_OPEN
        bne     @conn
        lda     SES_KEY
        cmp     #BK_STAR
        bne     :+
        jmp     ses_local
:       ldy     #ROW_STAT
        jsr     UI_CLRROW
        lda     #4
        sta     ZP_T1
        lda     #<STR_NOSRV
        ldx     #>STR_NOSRV
        ldy     #ROW_STAT
        jsr     UI_PRINT
        lda     MB_ERR
        jsr     UI_HEX2
        jsr     SES_PAUSE
        jmp     ses_local
@conn:  lda     #0
        sta     MB_ABORT        ; from here * is the lobby's own key
        ldy     #ROW_NOTE
        jsr     UI_CLRROW
        lda     #3
        sta     SES_STATE
        lda     #0
        sta     SRX_WR
        sta     SRX_RD
        sta     LOBBY_CNT
        sta     MENU_SEL
        sta     NET_ACTIVE
        sta     NET_DROPPED
        lda     #$FF
        sta     MENU_PREV       ; a button held from power-on is no press
        sta     SES_KEY
        jsr     SES_PROBE       ; the cart's speed, for the telemetry
        ; ---- HELLO: [2+n][01][ver][name]
        lda     NAME_LEN
        clc
        adc     #2
        sta     TXBUF
        lda     #FT_HELLO
        sta     TXBUF+1
        lda     #PROTO_VER
        sta     TXBUF+2
        ldx     #0
:       lda     NAME_BUF,x
        sta     TXBUF+3,x
        inx
        cpx     NAME_LEN
        bne     :-
        txa
        clc
        adc     #3
        tax
        jsr     NET_WRITE
        ldy     #ROW_STAT
        jsr     UI_CLRROW
        lda     #4
        sta     ZP_T1
        lda     #<STR_SRVOK
        ldx     #>STR_SRVOK
        ldy     #ROW_STAT
        jsr     UI_PRINT
        jsr     SES_RENDER
        lda     #SES_LIST_FR-10 ; the first LIST soon
        sta     SES_TMR
        ; ---- lobby loop: one vblank, one pump per pass -----------------
@lobby: jsr     UI_WAITVBL
        jsr     SES_PUMP
        lda     NET_ACTIVE
        beq     :+
        jmp     @go
:       lda     NET_DROPPED     ; server went away under us
        beq     :+
        lda     #<STR_NOSRV
        ldx     #>STR_NOSRV
        jmp     ses_local_msg
:       lda     SES_KEY         ; * : a local game instead
        cmp     #BK_STAR
        bne     :+
        jsr     NET_CLOSE
        jmp     ses_local
:       jsr     SES_PAD
        cmp     MENU_PREV
        beq     @pace
        sta     MENU_PREV
        tay
        and     #$08            ; up
        bne     @up
        tya
        and     #$04            ; down
        bne     @dn
        tya
        and     #$80            ; fire or #
        bne     @join
        jmp     @pace
@up:    lda     MENU_SEL
        beq     @rr
        dec     MENU_SEL
        jmp     @rr
@dn:    lda     MENU_SEL
        clc
        adc     #1
        cmp     LOBBY_CNT
        bcs     @rr
        sta     MENU_SEL
@rr:    jsr     SES_RENDER
        jmp     @pace
@join:  jsr     SES_JOIN
@pace:  inc     SES_TMR
        lda     SES_TMR
        cmp     #SES_LIST_FR
        bcc     @lobby
        lda     #0
        sta     SES_TMR
.if ::AUTO_JOIN
        lda     LOBBY_CNT
        beq     :+
        lda     #0
        sta     MENU_SEL
        jsr     SES_JOIN
:
.endif
        lda     #1              ; LIST
        sta     TXBUF
        lda     #FT_LIST
        sta     TXBUF+1
        ldx     #2
        jsr     NET_WRITE
        jmp     @lobby

        ; ---- matched ---------------------------------------------------
@go:    lda     #0
        sta     MB_ABORT
        lda     #4
        sta     SES_STATE
        jsr     UI_CLS
        jsr     ses_title
        lda     #<STR_VS
        ldx     #>STR_VS
        ldy     #7
        jsr     UI_CENTRE
        lda     #<OPP_NAME
        ldx     #>OPP_NAME
        ldy     #9
        jsr     UI_CENTRE
        lda     NET_ROLE
        bne     @g2
        lda     #<STR_YOU1
        ldx     #>STR_YOU1
        jmp     @g3
@g2:    lda     #<STR_YOU2
        ldx     #>STR_YOU2
@g3:    ldy     #12
        jsr     UI_CENTRE
        lda     #<STR_PAD1
        ldx     #>STR_PAD1
        ldy     #15
        jsr     UI_CENTRE
        lda     #<STR_MENUS
        ldx     #>STR_MENUS
        ldy     #17
        jsr     UI_CENTRE
        ; hold it up long enough to read. No pumping: the peer's INPUT stays
        ; in the FujiNet until our game is running
        lda     #<SES_HOLD_FR
        sta     SES_TMR
        lda     #>SES_HOLD_FR
        sta     SES_TMR+1
@hold:  jsr     UI_WAITVBL
        lda     SES_TMR
        bne     :+
        dec     SES_TMR+1
:       dec     SES_TMR
        lda     SES_TMR
        ora     SES_TMR+1
        bne     @hold
        lda     #5
        sta     SES_STATE
        lda     #1
        sta     NET_MODE
        rts
.endproc

.proc ses_title
        lda     #<STR_TITLE
        ldx     #>STR_TITLE
        ldy     #ROW_TITLE
        jmp     UI_CENTRE
.endproc

; ses_local_msg -- A/X = notice; show it, pause, fall through to local.
.proc ses_local_msg
        pha
        txa
        pha
        ldy     #ROW_STAT
        jsr     UI_CLRROW
        pla
        tax
        pla
        ldy     #ROW_STAT
        jsr     UI_CENTRE
        jsr     SES_PAUSE
.endproc
.proc ses_local
        lda     #0
        sta     MB_ABORT
        sta     NET_MODE
        sta     NET_ACTIVE
        lda     #6
        sta     SES_STATE
        rts
.endproc

; SES_PAUSE -- ~2 s.
; SES_PROBE -- how fast the cart answers, for the in-game telemetry: 16
; STATUS transactions, each timed with the console spinning on it, in ANTIC
; VCOUNT steps (2 scanlines, 127 us). An interrupt that outlasts a step
; loses it, so the times are a little short, never long. A reply slower
; than 255 steps counts 255; one that never comes ends the probe.
PRB_N = 16
.proc SES_PROBE
        lda     #$FF
        sta     PRB_MIN
        lda     #0
        sta     PRB_MAX
        sta     PRB_AVG
        sta     PRB_SUM
        sta     PRB_SUM+1
        lda     #PRB_N
        sta     PRB_CNT
@one:   jsr     NETQ_STATUS
        jsr     MB_LAUNCH
        lda     #0
        sta     ZP_T1           ; steps
        lda     ANTIC_VCOUNT
        sta     ZP_T2
@spin:  lda     FN_ACKS
        cmp     MB_SEQ
        beq     @got
        lda     ANTIC_VCOUNT
        cmp     ZP_T2
        beq     @spin
        sta     ZP_T2
        inc     ZP_T1
        bne     @spin
        ; 255 steps: count it so, then wait it out (a second at most)
        dec     ZP_T1
        lda     #60
        sta     ZP_T3
        lda     B_RTCLOKL
        sta     ZP_T2
@slow:  lda     FN_ACKS
        cmp     MB_SEQ
        beq     @got
        lda     B_RTCLOKL
        cmp     ZP_T2
        beq     @slow
        sta     ZP_T2
        dec     ZP_T3
        bne     @slow
        lda     #$FF            ; gone: no more probing
        sta     PRB_MAX
        rts
@got:   jsr     MB_RESULT
        lda     ZP_T1
        cmp     PRB_MIN
        bcs     :+
        sta     PRB_MIN
:       cmp     PRB_MAX
        bcc     :+
        sta     PRB_MAX
:       clc
        adc     PRB_SUM
        sta     PRB_SUM
        bcc     :+
        inc     PRB_SUM+1
:       dec     PRB_CNT
        bne     @one
        lda     PRB_SUM+1       ; / 16
        ldx     #4
:       lsr     a
        ror     PRB_SUM
        dex
        bne     :-
        lda     PRB_SUM
        sta     PRB_AVG
        rts
.endproc

.proc SES_PAUSE
        ldx     #120
:       jsr     UI_WAITVBL
        dex
        bne     :-
        rts
.endproc

; SES_PAD -- controller 1 for the menus. A = $08 up, $04 down (the stick's
; Y pot, from the BIOS's copy), $80 fire (the bottom button, or #).
POT_NOTREADY = $E4
.proc SES_PAD
        lda     #0
        sta     ZP_T1
        lda     B_PADDL0+1
        cmp     #$40
        bcs     :+
        lda     #$08
        sta     ZP_T1
:       lda     B_PADDL0+1
        cmp     #$B0
        bcc     :+
        cmp     #POT_NOTREADY
        beq     :+              ; nothing there
        lda     #$04
        sta     ZP_T1
:       lda     GTIA_TRIG0
        bne     :+
        lda     ZP_T1
        ora     #$80
        sta     ZP_T1
:       lda     SES_KEY
        cmp     #BK_HASH
        bne     :+
        lda     #$FF
        sta     SES_KEY
        lda     ZP_T1
        ora     #$80
        rts
:       lda     ZP_T1
        rts
.endproc

; SES_JOIN -- challenge the entry under the cursor.
.proc SES_JOIN
        lda     LOBBY_CNT
        beq     @out
        ; entry = LOBBY_CACHE + 1 + 9 * sel
        lda     MENU_SEL
        asl     a
        asl     a
        asl     a
        clc
        adc     MENU_SEL
        tax                     ; X = 9 * sel
        lda     LOBBY_CACHE+9,x ; the status byte after the name
        beq     @ok
        ; busy: the server would just drop it, which looks like a dead button
        lda     #<STR_BUSY
        ldx     #>STR_BUSY
        ldy     #ROW_NOTE
        jmp     ses_note
@ok:    lda     #9
        sta     TXBUF
        lda     #FT_JOIN
        sta     TXBUF+1
        ldy     #0
:       lda     LOBBY_CACHE+1,x
        sta     TXBUF+2,y
        inx
        iny
        cpy     #8
        bne     :-
        ldx     #10
        jsr     NET_WRITE
        lda     #<STR_JOINING
        ldx     #>STR_JOINING
        ldy     #ROW_NOTE
        jmp     ses_note
@out:   rts
.endproc

.proc ses_note
        pha
        txa
        pha
        ldy     #ROW_NOTE
        jsr     UI_CLRROW
        pla
        tax
        pla
        ldy     #ROW_NOTE
        jmp     UI_CENTRE
.endproc

; ---------------------------------------------------------------------------
; SES_GETNAME -- Lobby username appkey (creator 1, app 1, key 0), one retry,
; 2-8 chars of A-Z0-9; else GUESTnn.
.proc SES_GETNAME
        lda     #2
        sta     SES_TRY         ; not a ZP_T*: the mailbox calls use them
@try:   lda     #0
        jsr     AK_OPEN
        beq     @retry
        jsr     AK_READ
        beq     @retry
        ldx     FN_RPLY         ; length lo; hi ignored, clamp to 8
        lda     FN_RPLY+1
        beq     :+
        ldx     #8
:       cpx     #9
        bcc     :+
        ldx     #8
:       cpx     #2
        bcc     @bad
        stx     NAME_LEN
        ldy     #0
@c:     lda     FN_RPLY+2,y
        cmp     #'0'
        bcc     @bad
        cmp     #'9'+1
        bcc     @okc
        cmp     #'a'            ; Lobby names are often typed in lower case
        bcc     :+
        cmp     #'z'+1
        bcs     @bad
        and     #$DF
:       cmp     #'A'
        bcc     @bad
        cmp     #'Z'+1
        bcs     @bad
@okc:   sta     NAME_BUF,y
        iny
        dex
        bne     @c
        lda     #0
        sta     NAME_BUF,y
        jmp     AK_CLOSE
@bad:   jsr     AK_CLOSE
        jmp     @guest
@retry: jsr     AK_CLOSE
        dec     SES_TRY
        bne     @try
@guest: ldx     #0
:       lda     STR_GUEST,x
        sta     NAME_BUF,x
        inx
        cpx     #5
        bne     :-
        ; two digits: the cart's sequence counter is the one thing that
        ; differs between power-ons; rigs add a per-console build seed
        lda     FN_ACKS
        eor     B_RTCLOKL
        eor     #<GUEST_SEED
        pha
        and     #$0F
        jsr     @dig
        sta     NAME_BUF+5
        pla
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        jsr     @dig
        sta     NAME_BUF+6
        lda     #0
        sta     NAME_BUF+7
        lda     #7
        sta     NAME_LEN
        rts
@dig:   cmp     #10
        bcc     :+
        sbc     #10
:       ora     #'0'
        rts
.endproc

; ---------------------------------------------------------------------------
; SES_GETSERVER -- SRV_BUF = the devicespec to open. The 5200 Lobby hands a
; booted game its room's server URL through appkey creator 1 / app 1 /
; key GAME_APPKEY ("TCP://host:port/"); anything else -- no key, not a TCP
; URL -- means the endpoint baked in at build time.
.proc SES_GETSERVER
        ldx     #0
:       lda     SRV_SPEC,x
        sta     SRV_BUF,x
        beq     :+
        inx
        bne     :-
:       lda     #0
        sta     SRV_LOBBY
        lda     #GAME_APPKEY
        jsr     AK_OPEN
        beq     @close
        jsr     AK_READ
        beq     @close
        lda     FN_RPLY+1
        bne     @close          ; >= 256: not a URL we can use
        lda     FN_RPLY
        cmp     #8
        bcc     @close
        cmp     #SRV_BUF_LEN-3
        bcs     @close
        sta     ZP_T1
        ldx     #5              ; "TCP://", letters either case
:       lda     FN_RPLY+2,x
        cmp     #'a'
        bcc     :+
        and     #$DF
:       cmp     STR_TCP,x
        bne     @close
        dex
        bpl     :--
        lda     #'N'
        sta     SRV_BUF
        lda     #':'
        sta     SRV_BUF+1
        ldx     #0
:       lda     FN_RPLY+2,x
        sta     SRV_BUF+2,x
        inx
        cpx     ZP_T1
        bne     :-
        lda     #0
        sta     SRV_BUF+2,x
        lda     #1
        sta     SRV_LOBBY
@close: jmp     AK_CLOSE
.endproc

; ---------------------------------------------------------------------------
; SES_PUMP -- one STATUS, one bounded READ into the stream ring, then
; extract and dispatch every complete frame.
.proc SES_PUMP
        jsr     NET_STATUS
        lda     MB_OK
        beq     @parse
        lda     NAVAIL_HI
        bne     @cap
        lda     NAVAIL_LO
        beq     @parse
        cmp     #64
        bcc     @rd
@cap:   lda     #64
@rd:    sta     NREQ
        ; no more than the ring has room for: 127 - (wr - rd). Never skip a
        ; read for want of room -- a frame bigger than what is buffered
        ; would then never complete.
        lda     SRX_WR
        sec
        sbc     SRX_RD
        and     #$7F
        eor     #$7F            ; 127 - buffered
        beq     @parse
        cmp     NREQ
        bcs     :+
        sta     NREQ
:       jsr     NET_READ
        ldx     NGOT
        beq     @parse
        ldy     #0
        ldx     SRX_WR
:       lda     FN_RPLY,y
        sta     SRXACC,x
        inx
        txa
        and     #$7F
        tax
        iny
        cpy     NGOT
        bne     :-
        stx     SRX_WR
@parse: ; buffered = (wr - rd) & $7F
        lda     SRX_WR
        sec
        sbc     SRX_RD
        and     #$7F
        cmp     #2
        bcc     @done
        sta     ZP_T1           ; buffered
        ; ---- framing check. A bare length-prefixed stream: one byte lost
        ; or doubled misframes everything after it. Validate (type, len)
        ; against what the server can emit; on a mismatch drop one byte and
        ; rescan until the stream re-aligns.
        ldx     SRX_RD
        lda     SRXACC,x
        sta     ZP_T2           ; len (type + payload)
        inx
        txa
        and     #$7F
        tax
        lda     SRXACC,x         ; type
        cmp     #$10
        bcs     @slip
        tay
        lda     FLEN_MIN,y
        beq     @slip           ; a type that never arrives inbound
        cmp     ZP_T2
        beq     :+
        bcs     @slip           ; len below this type's minimum
:       lda     ZP_T2
        cmp     FLEN_MAX,y
        beq     :+
        bcs     @slip           ; len above this type's maximum
:       ; complete?  need len + 1 bytes
        lda     ZP_T2
        cmp     ZP_T1
        bcs     @done
        ; extract len+1 bytes into SFRM
        ldx     SRX_RD
        ldy     #0
:       lda     SRXACC,x
        sta     SFRM,y
        inx
        txa
        and     #$7F
        tax
        iny
        cpy     ZP_T2
        bcc     :-
        beq     :-
        stx     SRX_RD
        jsr     SES_ONFRAME
        jmp     @parse
@slip:  lda     SRX_RD
        clc
        adc     #1
        and     #$7F
        sta     SRX_RD
        lda     DIAG_SLIP
        cmp     #$FF
        beq     @parse
        inc     DIAG_SLIP
        jmp     @parse
@done:  rts
.endproc

; ---------------------------------------------------------------------------
; SES_ONFRAME -- dispatch FRMBUF = [len][type][payload].
.proc SES_ONFRAME
        lda     SFRM+1
        cmp     #FT_LOBBY
        bne     :+
        jmp     @lobby
:       cmp     #FT_START
        bne     :+
        jmp     @start
:       cmp     #FT_PEER_LEFT
        bne     :+
        jmp     @pl
:       rts                     ; PONG, and anything of a match
@lobby:
        lda     NET_ACTIVE
        bne     @lout
        ; count, then 9 bytes per entry; clamp to 8 and make sure the frame
        ; really carries that many
        lda     SFRM+2
        cmp     #9
        bcc     :+
        lda     #8
:       sta     ZP_T1
        asl     a
        asl     a
        asl     a
        clc
        adc     ZP_T1           ; 9 * count
        clc
        adc     #2
        cmp     SFRM
        beq     :+
        bcs     @lout
:       lda     ZP_T1
        sta     LOBBY_CNT
        sta     LOBBY_CACHE
        lda     MENU_SEL
        cmp     LOBBY_CNT
        bcc     :+
        lda     #0
        sta     MENU_SEL
:       ldx     #0
:       lda     SFRM+3,x
        sta     LOBBY_CACHE+1,x
        inx
        cpx     #72
        bne     :-
        jmp     SES_RENDER
@lout:  rts
@start:
        ; role seed_lo seed_hi delay opp[8]
        lda     SFRM+2
        and     #1
        sta     NET_ROLE
        lda     SFRM+3
        sta     SEED_LO
        lda     SFRM+4
        sta     SEED_HI
        lda     SFRM+5
        bne     :+
        lda     #1
:       cmp     #16
        bcc     :+
        lda     #15             ; the rings hold 2d + 1 <= 32 ticks
:       sta     NET_DELAY
        ldx     #0
:       lda     SFRM+6,x
        sta     OPP_NAME,x
        inx
        cpx     #8
        bne     :-
        lda     #0
        sta     OPP_NAME+8
        lda     #1
        sta     NET_MODE
        sta     NET_ACTIVE      ; matched (the engine arms after the clear)
        rts
@pl:    lda     #1
        sta     PEER_WHY        ; the server saw the peer go, cleanly
        sta     NET_DROPPED
        rts
.endproc

; ---------------------------------------------------------------------------
; SES_RENDER -- prompt, then the lobby rows from LOBBY_CACHE with a cursor.
.proc SES_RENDER
        lda     #4
        sta     ZP_T1
        lda     #<STR_PICK
        ldx     #>STR_PICK
        ldy     #ROW_PROMPT
        jsr     UI_PRINT
        lda     #0
        sta     ZP_T4           ; entry index
@row:   lda     ZP_T4
        clc
        adc     #ROW_LIST
        tay
        jsr     UI_CLRROW
        lda     ZP_T4
        cmp     LOBBY_CNT
        bcs     @next
        lda     #6
        sta     UI_COL
        lda     #' '
        ldx     ZP_T4
        cpx     MENU_SEL
        bne     :+
        lda     #'>'
:       jsr     UI_CHR
        lda     #' '
        jsr     UI_CHR
        lda     ZP_T4
        asl     a
        asl     a
        asl     a
        clc
        adc     ZP_T4
        tax
        ldy     #8
:       lda     LOBBY_CACHE+1,x
        jsr     UI_CHR
        inx
        dey
        bne     :-
        lda     LOBBY_CACHE+1,x ; status
        beq     @next
        lda     #<STR_INGAME
        ldx     #>STR_INGAME
        jsr     UI_PUTS
@next:  inc     ZP_T4
        lda     ZP_T4
        cmp     #8
        bcc     @row
        lda     LOBBY_CNT       ; an empty lobby says so
        bne     :+
        lda     #<STR_EMPTY
        ldx     #>STR_EMPTY
        ldy     #ROW_LIST
        jmp     UI_CENTRE
:       rts
.endproc

        .segment "RODATA"
; Inbound frame length bounds (len = type + payload), indexed by type.
; 0 = a type that only ever travels outbound. Mirror the server: LOBBY is
; capped at 8 entries (2 + 9*8), STATE is 3 (END) / 5 (BEGIN) / up to
; RS_CHUNK + 3.
FLEN_MIN:
        .byte   0, 0, 0, 2, 0, 13, 7, 5, 3, 3, 0, 1, 0, 1, 0, 0
FLEN_MAX:
        .byte   0, 0, 0, 74, 0, 13, 7, 5, RS_CHUNK+3, 3, 0, 1, 0, 1, 0, 0
        .segment "SESCODE"

        .segment "RODATA"
        .include "srv_endpoint.inc"     ; SRV_SPEC, generated by the Makefile

STR_TCP:        .byte "TCP://"
STR_TITLE:      .byte "BALLBLAZER  -  FUJINET", 0
STR_NOFN:       .byte "NO FUJINET - LOCAL GAME", 0
STR_NOLINK:     .byte "FUJINET NOT READY - LOCAL GAME", 0
STR_STAR:       .byte "*: LOCAL GAME", 0
STR_NOSRV:      .byte "NO SERVER - LOCAL GAME ", 0
STR_CONN:       .byte "CONNECTING...", 0
STR_SRVOK:      .byte "CONNECTED", 0
STR_NAME:       .byte "NAME: ", 0
STR_PICK:       .byte "FIRE: PLAY    *: LOCAL GAME", 0
STR_EMPTY:      .byte "WAITING FOR PLAYERS", 0
STR_JOINING:    .byte "JOINING", 0
STR_BUSY:       .byte "ALREADY IN A GAME", 0
STR_INGAME:     .byte "  IN GAME", 0
STR_VS:         .byte "VS", 0
STR_YOU1:       .byte "YOU ARE THE TOP VIEW (HOST)", 0
STR_YOU2:       .byte "YOU ARE THE BOTTOM VIEW", 0
STR_PAD1:       .byte "PLAY WITH CONTROLLER 1", 0
STR_MENUS:      .byte "HOST: # GAME LENGTH, START TO PLAY", 0
STR_GUEST:      .byte "GUEST"
STR_GONE:       .byte "OPPONENT LEFT", 0
STR_LOST:       .byte "CONNECTION LOST", 0
STR_RESET:      .byte "PRESS RESET", 0
STR_DIAG:       .byte "SLIP REJ TMO ERR", 0

        .segment "SESCODE"
