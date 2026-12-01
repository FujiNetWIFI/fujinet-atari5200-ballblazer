; boot.s -- from the intro to the game, and the game's ways into bank N.
;
; The cart header still starts the Lucasfilm intro ($BFFE = $BC7E); its
; closing JMP $4C00 ($BD9A) comes to NET_ENTRY instead. NET_ENTRY puts the
; RAM stubs in place, runs the session in bank N, and hands over to the
; game's cold start $4C00 on both consoles alike. The game's init clears
; RAM; NET_POSTCLEAR (from the clear's thunk) arms the lockstep engine on
; the far side of it.
;
; GCODE is bank G (the space the moved sound engine left): the thunks the
; patched call sites jump to, each a far call into N.

.ifndef BUILD_KIND
BUILD_KIND = 1                  ; 0 hook (local only), 1 net, 2 solo
.endif
.ifndef SOLO_DELAY
SOLO_DELAY = 2
.endif

        .import __STUBS_LOAD__, __STUBS_RUN__, __STUBS_SIZE__

        .segment "GCODE"

; NET_ENTRY -- the intro is done. Interrupts off (its VBI lives in G), the
; stubs into RAM, the session in N, then the game.
.proc NET_ENTRY
        sei
        cld
        lda     #0
        sta     ANTIC_NMIEN
        sta     POKEY_IRQEN
        ldx     #$FF
        txs
        lda     #$04            ; pots on: a 5200 reads a pot that is off
        sta     GTIA_CONSOL     ;   as 228, a stick held down
        ldx     #0
:       lda     __STUBS_LOAD__,x
        sta     __STUBS_RUN__,x
        inx
        cpx     #<__STUBS_SIZE__
        bne     :-
        lda     #CUR_G
        sta     CUR_BANK
        lda     #0
        sta     PUMP_BUSY
        lda     VVBLKI          ; the BIOS's own, for our screens later
        sta     BIOS_VBI
        lda     VVBLKI+1
        sta     BIOS_VBI+1
        lda     #<NET_BOOT
        sta     FAR_TGT
        lda     #>NET_BOOT
        sta     FAR_TGT+1
        jsr     FARCALL         ; the session; back with NET_MODE set
        ; ---- handover: the game's cold start, as the intro would have
        sei
        lda     #0
        sta     ANTIC_NMIEN
        sta     POKEY_IRQEN
        ldx     #7
:       sta     POKEY_AUDF1,x
        dex
        bpl     :-
        ldx     #$FF
        txs
        lda     #$04
        sta     GTIA_CONSOL
        jmp     G_INIT
.endproc

; T_GATE -- the logic frame's first four bytes ($4CD6: inc $B6 / lda #0)
; are a JSR here. NET_GATE says whether tick T may run (C set): then do
; what those bytes did and go on. If not, the frame is dropped exactly as
; the game drops one that overran: back to the caller with the lock
; released, $B6 and $BA untouched.
.proc T_GATE
        lda     #<NET_GATE
        sta     FAR_TGT
        lda     #>NET_GATE
        sta     FAR_TGT+1
        jsr     FARCALL
        bcc     @skip
        inc     G_FRAME
        lda     #0
        rts
@skip:  pla                     ; the return into $4CD9
        pla
        inc     G_LOCK          ; what $4E2D does at the frame's end
        rts
.endproc

; T_SOUND / T_SNDINIT / T_FIELD -- the moved engine's entry points.
.proc T_SOUND
        lda     #<ENG_AEB3
        sta     FAR_TGT
        lda     #>ENG_AEB3
        sta     FAR_TGT+1
        jmp     FARCALL
.endproc

.proc T_SNDINIT
        lda     #<ENG_B239
        sta     FAR_TGT
        lda     #>ENG_B239
        sta     FAR_TGT+1
        jmp     FARCALL
.endproc

.proc T_FIELD
        lda     #<ENG_B7E7
        sta     FAR_TGT
        lda     #>ENG_B7E7
        sta     FAR_TGT+1
        jmp     FARCALL
.endproc

; T_CLEAR -- the game's RAM clear ($B795: zero page and $0300-$3FFF), then
; our buffers set up again behind it.
.proc T_CLEAR
        lda     #<ENG_B795
        sta     FAR_TGT
        lda     #>ENG_B795
        sta     FAR_TGT+1
        jsr     FARCALL
        lda     #<NET_POSTCLEAR
        sta     FAR_TGT
        lda     #>NET_POSTCLEAR
        sta     FAR_TGT+1
        jsr     FARCALL
        ldy     #0              ; as the clear leaves it (the caller loops
        rts                     ;   on nothing; kept for form)
.endproc

; ---------------------------------------------------------------------------
        .segment "SESCODE"

; NET_BOOT -- in N, from NET_ENTRY: the session (or, in test builds, SOLO
; lockstep), leaving NET_MODE, NET_ROLE, NET_DELAY and the seed in page 2.
.proc NET_BOOT
        lda     #0
        ldx     #$28
:       sta     NET_ACTIVE,x    ; the STAT block
        dex
        bpl     :-
        lda     #$FF
        sta     LAST_KEY
.if ::BUILD_KIND = 1
        jsr     SES_MAIN
        jsr     UI_OFF
        lda     NET_MODE
        bne     @out
        ; local: the stock game on this console, a seed of its own
        lda     #0
        sta     NET_DELAY
        sta     NET_ROLE
        lda     FN_ACKS
        eor     B_RTCLOKL
        sta     SEED_LO
        lda     B_RTCLOKH
        sta     SEED_HI
.elseif ::BUILD_KIND = 2
        lda     #2
        sta     NET_MODE
        lda     #SOLO_DELAY
        sta     NET_DELAY
        lda     #0
        sta     NET_ROLE
        lda     #$E1
        sta     SEED_LO
        lda     #$AC
        sta     SEED_HI
.else
        lda     #0
        sta     NET_MODE
        sta     NET_DELAY
        sta     NET_ROLE
        lda     #$E1
        sta     SEED_LO
        lda     #$AC
        sta     SEED_HI
.endif
@out:   rts
.endproc

; NET_POSTCLEAR -- in N, from the game's init right after its RAM clear
; (NMIs off): our buffers, and the engine armed at tick 0.
.proc NET_POSTCLEAR
        jmp     LS_START
.endproc

; NET_COLD -- the keypad's RESET on our screens: the BIOS's cold start.
.proc NET_COLD
        sei
        lda     #0
        sta     ANTIC_NMIEN
        jmp     ($FFFC)
.endproc
