; defs.inc -- equates shared by every netcode module.
;
; Three address spaces meet here: the 5200 hardware and BIOS, the FujiNet
; cartridge mailbox at $B000 (mirrored from fujinet-firmware
; pico/atari-5200/firmware/include/fuji_mailbox.h), and the game's own RAM
; and code (measured, not assumed: emu/profile.lua, spikes/NOTES.md).

; ---------------------------------------------------------------- hardware
GTIA_GRAFP0     = $C00D         ; GRAFP0-3 $C00D-$C010, GRAFM $C011
GTIA_TRIG0      = $C010         ; read: 0 = pressed (TRIG0-3 $C010-$C013)
GTIA_PRIOR      = $C01B
GTIA_GRACTL     = $C01D
GTIA_CONSOL     = $C01F         ; bit 2 pots on, bits 0-1 keypad select
ANTIC_DMACTL    = $D400
ANTIC_CHBASE    = $D409
ANTIC_WSYNC     = $D40A
ANTIC_VCOUNT    = $D40B
ANTIC_NMIEN     = $D40E
POKEY_POT0      = $E800         ; read: POT0-7 $E800-$E807
POKEY_AUDF1     = $E800         ; write: AUDF1/AUDC1 .. AUDF4/AUDC4
POKEY_AUDCTL    = $E808
POKEY_KBCODE    = $E809
POKEY_IRQEN     = $E80E         ; write
POKEY_IRQST     = $E80E         ; read: bit 7 BREAK (top button), bit 6 key;
                                ;   0 = it happened
POKEY_SKCTL     = $E80F

; ---------------------------------------------------------------- BIOS
B_POKMSK        = $00
B_RTCLOKH       = $01           ; RTCLOK: $02 is the low byte, +1 per VBI
B_RTCLOKL       = $02           ;   (BIOS VBI only: the game reuses both)
B_CRITIC        = $03
B_ATRACT        = $04
B_SDLSTL        = $05           ; display list shadow
B_SDLSTH        = $06
B_SDMCTL        = $07
B_PCOLR0        = $08
B_COLOR1        = $0D           ; mode 2: character luminance
B_COLOR2        = $0E           ; mode 2: background
B_COLOR4        = $10           ; border
B_PADDL0        = $11           ; $11-$18: the BIOS VBI's copies of POT0-7
VVBLKI          = $0202
VVBLKD          = $0204
VDSLST          = $0206
VKYBDI          = $0208
VKYBDF          = $020A
VTRIGR          = $020C
VBRKOP          = $020E
BIOS_XITVBL     = $FCB2         ; pla tay pla tax pla rti (also the keypad exit)
BIOS_FONT       = $F8           ; CHBASE page of the BIOS font

; ---------------------------------------------------------------- banks
; A Super Cart maps one 32K bank at $4000-$BFFF; a read of $BFD0+4n selects
; bank n. Bank 3 (power-on) is the game (G), bank 0 the netcode (N).
; Switch only from RAM (bank.s): before fujinet-firmware #2563 the cart
; serves $FF for about a microsecond after a switch.
BANK_N          = 0
BANK_G          = 3
HOT_BANK        = $BFD0         ; + 4 * bank
CUR_N           = BANK_N * 4    ; CUR_BANK holds 4 * bank: lda HOT_BANK,x
CUR_G           = BANK_G * 4

; ---------------------------------------------------------------- mailbox
; Console -> cart is reads only: lda FN_RSEL+n selects register n, lda
; FN_RDAT+v writes v to it, lda FN_TX+b appends byte b. Only mailbox.s may
; touch $B500-$B7FF (tools/checkrom.py), always lda abs or abs,X/Y from a
; page-aligned base, never twice in a row at one address.
FN_RPLY         = $B000         ; 1K reply window
FN_ACKS         = $B400         ; echoes SEQ when the reply is ready
FN_STATUS       = $B401         ; bit 0: the ESP32 link is up
FN_ERR          = $B402
FN_RCMD         = $B403         ; $06 ACK / $15 NAK
FN_RXLO         = $B404
FN_RXHI         = $B405
FN_MAG0         = $B409         ; 'F'
FN_MAG1         = $B40A         ; 'N'
FN_RSEL         = $B500
FN_RDAT         = $B600
FN_TX           = $B700
FR_DEV          = $00
FR_CMD          = $01
FR_NPAR         = $02
FR_DRST         = $05
FR_SEQ          = $10

FNDEV_FUJI      = $70
FNDEV_N1        = $71
NETCMD_OPEN     = $4F
NETCMD_CLOSE    = $43
NETCMD_READ     = $52
NETCMD_WRITE    = $57
NETCMD_STATUS   = $53
OPEN_MODE_RW    = 12
CMD_OPEN_APPKEY = $DC
CMD_CLOSE_APPKEY = $DB
CMD_READ_APPKEY = $DD

; Mailbox wait budgets, in frames. The cart gives up on most commands after
; 5 s and on network OPEN/CLOSE after 90 s, and always echoes ACKSEQ.
MB_TMO_FAST     = 6*60
MB_TMO_OPEN     = 40*60         ; a connect that has not happened by now
                                ;   will not; the session falls back
PUMP_TMO        = 6*60          ; the in-game pump: frames per transaction

; ---------------------------------------------------------------- wire
; Frame type ids -- must match server/c (protocol v1, the INTV/NES family).
FT_HELLO        = $01
FT_LIST         = $02
FT_LOBBY        = $03
FT_JOIN         = $04
FT_START        = $05
FT_INPUT        = $06
FT_CRC          = $07
FT_STATE        = $08
FT_RESYNC       = $09
FT_BYE          = $0A
FT_PEER_LEFT    = $0B
FT_PING         = $0C
FT_PONG         = $0D
TM_MAGIC        = $B1           ; a PING carrying telemetry: [B1][16 bytes]
TM_LEN          = 17            ;   (any relay answers a PING with a PONG;
                                ;   bb-relay also logs this one)
PROTO_VER       = 1

; An input record, in the rings and on the wire (INPUT payload after the
; tick): pot X, pot Y, buttons. Buttons: bit 0 the bottom button, bit 1 the
; top button, bit 2 a key is down, bits 3-6 its code (KBCODE >> 1 & $0F).
REC_LEN         = 3
RING_N          = 32            ; ticks; holds T..T+2d, so d <= 15
BTN_TRIG        = $01
BTN_TOP         = $02
BTN_KEY         = $04
POT_MID         = $72

; ---------------------------------------------------------------- the game
; Ballblazer runs one logic frame ($4CD6) per VBI from its VBI handler
; ($4CBB), or deferred to the main thread when the renderer holds the lock
; ($B4); the main thread only renders. The tick is one logic frame.
G_INIT          = $4C00         ; cold start after the intro
G_VBI           = $4CBB         ; its VVBLKI: pha txa pha tya pha, then
G_VBI_BODY      = $4CC0         ;   the body, which leaves through
G_VBI_EXIT      = $4CD0         ;   pla tay pla tax pla rti
G_LOCK          = $B4           ; 0 idle, $FF logic running, >0 renderer
G_FRAME         = $B6           ; +1 per logic frame; parity orders P0/P1
G_VIEWCHG       = $B7           ; view changes, for the whoosh ($4DF5)
G_STATE         = $A1           ; $01 title, $02 options, $04 pre-serve,
                                ;   $80 play, $08 over, $10/$20 goal, $40 OT
G_PAUSED        = $B9
G_DEMO          = $B8
G_KEYSEL        = $C4           ; CONSOL shadow: bit 0 = the controller the
                                ;   keypad routine reads this frame
G_CURSOR        = $12D7         ; options: 0 P0 droid, 1 P1 droid, 2 minutes
G_MINUTES       = $12D9
G_DROID0        = $23DE         ; droid level, 0 = human
G_DROID1        = $33DE
CURSOR_MINUTES  = 2

; The view facing. The logic sets the facing it wants ($11/$25); when a
; render flips the DLIs copy it to $0C/$20, which the renderer AND the logic
; steer by. The logic now reads sim copies instead (SIM_FACE0/1, committed
; by the gate K_FACE ticks after a change, as the DLI's commit lags by 0-2
; frames: emu/profile.lua), and $B7, which the DLIs no longer touch.
G_FACEWANT0     = $11
G_FACEWANT1     = $25
SIM_FACE0       = $E0           ; zero page the game never uses after init
SIM_FACE1       = $F0
K_FACE          = 2

BK_STAR         = $0A           ; the BIOS keypad handler's codes (our
BK_HASH         = $0B           ;   screens: VKYBDF)
BK_START        = $0C
BK_PAUSE        = $0D
BK_RESET        = $0E

KC_START        = $0C           ; key codes as KBCODE >> 1 (the game's)
KC_PAUSE        = $08
KC_RESET        = $04
KC_HASH         = $01
KC_ZERO         = $02
KC_STAR         = $03

; ---------------------------------------------------------------- zero page
; The game owns all of zero page. Netcode that runs inside the game (gate,
; pump) saves what it borrows; the session and the screens own it outright
; (the game clears it at init).
ZP_PTR          = $FE           ; 2 bytes, borrowed: saved by the users
