; bank.s -- moving between the game's bank (G) and ours (N).
;
; STUBS runs from RAM (page 2; NET_ENTRY copies it there): a bank switch
; must never be the instruction before a cart fetch, because a cart on
; firmware older than fujinet-firmware #2563 serves $FF for about a
; microsecond after one. Every switch here is followed by RAM-only code
; until the next cart fetch.
;
; CUR_BANK (4 * the bank mapped) is written BEFORE each switch, so an NMI
; at any point restores the right bank: the VBI stub maps N for the pump,
; maps G for the game's VBI, then maps CUR_BANK back. The DLIs never
; switch: everything they run or read is identical in both banks.
;
; COMMON sits at the same address in both banks: code either may call
; without switching.

        .segment "STUBS"

; FARCALL -- call FAR_TGT in N, return to G. A, X, Y and the flags go in
; and come out as the callee leaves them.
.proc FARCALL
        php
        sta     FAR_A
        lda     #CUR_N
        sta     CUR_BANK
        bit     HOT_BANK+CUR_N  ; map N
        lda     FAR_A
        plp
        jsr     jmpt
::FAR_RET:                      ; (the engine-equivalence recorder's mark)
        php
        sta     FAR_A
        lda     #CUR_G
        sta     CUR_BANK
        bit     HOT_BANK+CUR_G  ; map G
        lda     FAR_A
        plp
        rts
jmpt:   jmp     (FAR_TGT)
.endproc

; VBI_STUB -- the game's VVBLKI ($4C9D installs it instead of $4CBB). One
; step of the network pump in N, then the game's own VBI body in G, then
; back to whatever bank was mapped. The BIOS jumps here with nothing
; pushed; RTI at the end.
.proc VBI_STUB
        pha
        txa
        pha
        tya
        pha
        inc     NET_FRAMES
        bne     :+
        inc     NET_FRAMES+1
:       lda     CUR_BANK
        pha                     ; the bank to come back to
        lda     PUMP_BUSY       ; a pump step this one interrupted: skip
        bne     @game
        inc     PUMP_BUSY
        lda     #CUR_N
        sta     CUR_BANK
        bit     HOT_BANK+CUR_N  ; map N
        cld
        jsr     PUMP_STEP
        dec     PUMP_BUSY
@game:  lda     #CUR_G
        sta     CUR_BANK
        bit     HOT_BANK+CUR_G  ; map G
        ; the game's VBI body leaves through pla tay pla tax pla rti: give it
        ; a frame to return to us
        lda     #>@back
        pha
        lda     #<@back
        pha
        php
        pha
        pha
        pha
        jmp     G_VBI_BODY
@back:  lda     PUMP_BUSY       ; and a second step: what the gate just
        bne     @rest           ;   queued goes out this frame, and a
        inc     PUMP_BUSY       ;   quick reply buys another transaction
        lda     #CUR_N
        sta     CUR_BANK
        bit     HOT_BANK+CUR_N
        cld
        jsr     PUMP_STEP
        dec     PUMP_BUSY
@rest:  pla
        sta     CUR_BANK
        tax
        lda     HOT_BANK,x      ; map it again
        pla
        tay
        pla
        tax
        pla
        rti
.endproc

; HOT_TO_N / HOT_TO_G -- switch for good (session, handover, screens).
; Clobber A only.
.proc TO_N
        lda     #CUR_N
        sta     CUR_BANK
        bit     HOT_BANK+CUR_N
        rts
.endproc

.proc TO_G
        lda     #CUR_G
        sta     CUR_BANK
        bit     HOT_BANK+CUR_G
        rts
.endproc

; ---------------------------------------------------------------------------
        .segment "COMMON"

; POKEY RANDOM is a free-running counter: two consoles never read the same
; value. Every read the game makes goes through one of these instead, which
; step a sim-space generator (seeded from START, in the CRC and the resync
; image). Each keeps X, Y and the flags the replaced instruction would have
; left alone; the generator is shifts and EORs, so decimal mode cannot
; touch it. Called from both banks.

; RND_LDA -- lda $E80A: A = value, N/Z from it, C/V/D kept.
.proc RND_LDA
        php
        jsr     PRNG_NEXT
        plp
        lda     RNDVAL
        rts
.endproc

; RND_LDY -- ldy $E80A: Y = value, N/Z from it, A/C/V kept.
.proc RND_LDY
        php
        pha
        jsr     PRNG_NEXT
        pla
        plp
        ldy     RNDVAL
        rts
.endproc

; RND_CMP -- cmp $E80A: A and V kept; N, Z, C as CMP sets them.
.proc RND_CMP
        php
        pha
        jsr     PRNG_NEXT
        pla
        plp
        cmp     RNDVAL
        rts
.endproc

; PRNG_NEXT -- xorshift16 (7, 9, 8); RNDVAL = A = the new high byte. Keeps
; X and Y.
.proc PRNG_NEXT
        lda     RNG_HI
        lsr     a
        lda     RNG_LO
        ror     a
        eor     RNG_HI
        sta     RNG_HI
        ror     a
        eor     RNG_LO
        sta     RNG_LO
        eor     RNG_HI
        sta     RNG_HI
        sta     RNDVAL
        rts
.endproc
