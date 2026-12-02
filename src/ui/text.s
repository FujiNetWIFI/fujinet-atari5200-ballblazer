; text.s -- the netcode's own screens: ANTIC mode 2, 40 x 24, in the BIOS
; font, on a display list in bank N. The screen (UI_SCR, vars.inc) sits in
; the game's field rows: free before the game starts (the session) and
; after it has stopped for good (the opponent-gone screen). Bank N is
; mapped whenever these run, and the BIOS's own VBI drives them.

        .segment "UIDL"         ; 1K aligned: a display list may not cross
UI_DL:  .byte   $70, $70, $70
        .byte   $42
        .word   UI_SCR
        .repeat 23
        .byte   $02
        .endrepeat
        .byte   $41
        .word   UI_DL

        .segment "SESCODE"

; UI_INIT -- our screen up, everything of the game's quiet: its VBI, DLIs,
; sound and sprites. The BIOS VBI keeps running (RTCLOK, the shadows), and
; the keypad interrupt lands in SES_KEYIRQ. Clears the screen.
.proc UI_INIT
        sei
        lda     #0
        sta     ANTIC_NMIEN
        sta     POKEY_IRQEN
        sta     POKEY_AUDCTL
        sta     B_CRITIC
        sta     B_ATRACT        ; the game used $04 as its own: the BIOS
                                ;   would take it for attract mode
        ldx     #7
:       sta     POKEY_AUDF1,x   ; silence
        dex
        bpl     :-
        sta     GTIA_GRACTL
        sta     GTIA_PRIOR
        ldx     #4
:       sta     GTIA_GRAFP0,x   ; GRAFP0-3, GRAFM
        dex
        bpl     :-
        lda     #<BIOS_XITVBL
        sta     VVBLKD
        lda     #>BIOS_XITVBL
        sta     VVBLKD+1
        lda     #<UI_RTI
        sta     VDSLST
        lda     #>UI_RTI
        sta     VDSLST+1
        lda     #<SES_KEYIRQ
        sta     VKYBDF
        lda     #>SES_KEYIRQ
        sta     VKYBDF+1
        lda     #<UI_TOPIRQ
        sta     VTRIGR
        lda     #>UI_TOPIRQ
        sta     VTRIGR+1
        lda     #$04            ; pots on, keypad of controller 1
        sta     GTIA_CONSOL
        lda     #BIOS_FONT
        sta     ANTIC_CHBASE
        lda     #<UI_DL
        sta     B_SDLSTL
        lda     #>UI_DL
        sta     B_SDLSTH
        lda     #$22            ; normal playfield, display list DMA
        sta     B_SDMCTL
        lda     #$0E
        sta     B_COLOR1        ; characters
        lda     #$84
        sta     B_COLOR2        ; background
        lda     #$00
        sta     B_COLOR4        ; border
        lda     #$FF
        sta     SES_KEY
        jsr     UI_CLS
        lda     #$02            ; keyboard scan, debounce off (as the game)
        sta     POKEY_SKCTL
        lda     #$40
        sta     B_POKMSK
        sta     POKEY_IRQEN
        sta     ANTIC_NMIEN     ; the VBI only
        cli
        rts
.endproc

UI_RTI: rti

; UI_OFF -- our screen down: interrupts and DMA off (NET_ENTRY hands over
; to the game's cold start next).
.proc UI_OFF
        sei
        lda     #0
        sta     ANTIC_NMIEN
        sta     POKEY_IRQEN
        sta     B_SDMCTL
        sta     ANTIC_DMACTL
        rts
.endproc

; UI_TOPIRQ -- the top button (BIOS: A pushed). Not used by the screens.
.proc UI_TOPIRQ
        pla
        rti
.endproc

; SES_KEYIRQ -- the keypad on our screens: A = code, A/X/Y pushed by the
; BIOS. A key 3 frames after the last keypad interrupt is a press (the BIOS
; scans with debounce off: a held key interrupts on every scan).
.proc SES_KEYIRQ
        cmp     #$10
        bcs     @out
        tay
        cld
        lda     B_RTCLOKL
        sec
        sbc     KEY_LAST_LO
        ldx     B_RTCLOKL
        stx     KEY_LAST_LO
        cmp     #3
        bcc     @out
        sty     SES_KEY
@out:   jmp     BIOS_XITVBL
.endproc

; UI_CLS -- clear the whole screen.
.proc UI_CLS
        lda     #0
        ldx     #0
:       sta     UI_SCR,x
        sta     UI_SCR+$100,x
        sta     UI_SCR+$200,x
        sta     UI_SCR+$2C0,x
        inx
        bne     :-
        rts
.endproc

; UI_WAITVBL -- until RTCLOK moves.
.proc UI_WAITVBL
        lda     B_RTCLOKL
:       cmp     B_RTCLOKL
        beq     :-
        rts
.endproc

; UI_AT -- ZP_PTR = UI_SCR + UI_ROW * 40 + UI_COL.
.proc UI_AT
        lda     UI_ROW
        asl     a
        asl     a
        asl     a               ; row * 8 (row < 32)
        sta     ZP_PTR
        lda     #0
        sta     ZP_PTR+1
        lda     ZP_PTR
        asl     a
        rol     ZP_PTR+1
        asl     a
        rol     ZP_PTR+1        ; row * 32
        clc
        adc     ZP_PTR          ; + row * 8
        bcc     :+
        inc     ZP_PTR+1
:       clc
        adc     UI_COL
        sta     ZP_PTR
        lda     ZP_PTR+1
        adc     #>UI_SCR
        sta     ZP_PTR+1
        rts
.endproc

; UI_CHR -- A (ASCII) at UI_ROW/UI_COL, which moves on. Keeps X, Y.
.proc UI_CHR
        pha
        txa
        pha
        tya
        pha
        jsr     UI_AT
        tsx
        lda     $0103,x         ; the character
        cmp     #$20
        bcc     @sp
        cmp     #$60
        bcs     @lc
        sec
        sbc     #$20            ; ATASCII $20-$5F -> internal $00-$3F
        jmp     @put
@lc:    cmp     #$7B
        bcs     @sp
        sbc     #$3F            ; a-z -> A-Z (C clear: -$40)
        jmp     @put
@sp:    lda     #0
@put:   ldy     #0
        sta     (ZP_PTR),y
        inc     UI_COL
        pla
        tay
        pla
        tax
        pla
        rts
.endproc

; UI_PUTS -- the NUL-terminated string at A/X (lo/hi) at UI_ROW/UI_COL.
.proc UI_PUTS
        sta     UI_PTRSAVE
        stx     UI_PTRSAVE+1
        ldy     #0
@l:     lda     UI_PTRSAVE
        sta     ZP_PTR
        lda     UI_PTRSAVE+1
        sta     ZP_PTR+1
        lda     (ZP_PTR),y
        beq     @out
        jsr     UI_CHR
        iny
        bne     @l
@out:   rts
.endproc

; UI_PRINT -- string A/X at row Y, column ZP_T1.
.proc UI_PRINT
        sty     UI_ROW
        pha
        lda     ZP_T1
        sta     UI_COL
        pla
        jmp     UI_PUTS
.endproc

; UI_CENTRE -- string A/X centred on row Y.
.proc UI_CENTRE
        sty     UI_ROW
        sta     UI_PTRSAVE
        stx     UI_PTRSAVE+1
        sta     ZP_PTR
        stx     ZP_PTR+1
        ldy     #0
:       lda     (ZP_PTR),y
        beq     :+
        iny
        bne     :-
:       sty     ZP_T1
        lda     #40
        sec
        sbc     ZP_T1
        lsr     a
        sta     UI_COL
        lda     UI_PTRSAVE
        ldx     UI_PTRSAVE+1
        jmp     UI_PUTS
.endproc

; UI_CLRROW -- blank row Y.
.proc UI_CLRROW
        sty     UI_ROW
        lda     #0
        sta     UI_COL
        jsr     UI_AT
        lda     #0
        ldy     #39
:       sta     (ZP_PTR),y
        dey
        bpl     :-
        rts
.endproc

; UI_HEX2 -- A as two hex digits at UI_ROW/UI_COL.
.proc UI_HEX2
        pha
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        jsr     @dig
        pla
        and     #$0F
@dig:   cmp     #10
        bcc     :+
        adc     #6              ; C set: +7
:       adc     #'0'
        jmp     UI_CHR
.endproc

; UI_DEC -- A (0-99) as two decimal digits at UI_ROW/UI_COL.
.proc UI_DEC
        ldx     #0
:       cmp     #10
        bcc     :+
        sbc     #10
        inx
        bne     :-
:       pha
        txa
        clc
        adc     #'0'
        jsr     UI_CHR
        pla
        clc
        adc     #'0'
        jmp     UI_CHR
.endproc
