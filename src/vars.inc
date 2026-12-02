; vars.inc -- netcode state.
;
; Ballblazer leaves very little RAM alone (emu/profile.lua, spikes/NOTES.md):
;   $0208-$02FF  page 2 past the BIOS vectors: never cleared by the game.
;                Everything that must outlive the game's init (JMP $4C00:
;                RAM clear) lives here: the RAM stubs, the STAT block, the
;                session's result.
;   $098A-$0AFF  cleared at init, then never touched: the runtime buffers,
;                set up again after the clear (NET_POSTCLEAR).
;   $xxC6-$xxFF  the tails of the field-row pages $1A-$2F and $3C-$3F: past
;                anything ANTIC fetches (a row is $00-$A7) and the row tables
;                ($A8-$C5). Also cleared at init.
; Session-only buffers live in the field rows ($1000+), which are free
; before the game starts and are rebuilt by its init.
;
; The STAT block sits at a fixed address ($021C) so the Lua rigs can read
; it without a symbol file; keep its order stable and append only.

        .segment "STAT"         ; $021C
NET_ACTIVE:     .res 1          ; +00 1 = lockstep armed
NET_ROLE:       .res 1          ; +01 0 = host (seat 0, top view), 1 = guest
NET_DROPPED:    .res 1          ; +02 peer gone (either way)
PEER_WHY:       .res 1          ; +03 1 = server said so, 0 = we timed out
PEER_SCR:       .res 1          ; +04 peer-left screen is up
TICK_LO:        .res 1          ; +05 sim tick
TICK_HI:        .res 1          ; +06
DIAG_SLIP:      .res 1          ; +07 stream re-framings
DIAG_REJ:       .res 1          ; +08 refused state chunks
DIAG_TMO:       .res 1          ; +09 mailbox timeouts
DIAG_ERR:       .res 1          ; +0A error replies
RESYNC_HOLD:    .res 1          ; +0B sim frozen for a state push
RS_PEND:        .res 1          ; +0C a resync is wanted
HUD_LEAD:       .res 1          ; +0D slack (remote WM - T) at the last feed
HUD_STL:        .res 1          ; +0E skipped logic frames (saturating)
HUD_RSY:        .res 1          ; +0F resyncs completed
HUD_HLD:        .res 1          ; +10 hold frames (saturating)
RS_GATE:        .res 1          ; +11 last push: 1 quiet, 2 at the cap
RS_WAITED:      .res 1          ; +12 ticks the last push waited
NET_DELAY:      .res 1          ; +13 d
RMT_WM_LO:      .res 1          ; +14 remote watermark
RMT_WM_HI:      .res 1          ; +15
CRC_LO:         .res 1          ; +16 last checksum
CRC_HI:         .res 1          ; +17
CRC_MIS:        .res 1          ; +18 CRC mismatches seen
NET_MODE:       .res 1          ; +19 0 local, 1 net, 2 solo (test builds)
SES_STATE:      .res 1          ; +1A session progress, for rigs
HUD_POLL:       .res 1          ; +1B transactions / 256 (saturating)
TRACE_LO:       .res 1          ; +1C full-state checksum of the tick just
TRACE_HI:       .res 1          ; +1D   fed (TRACE builds: the det gate)
TRACE_TICK_LO:  .res 1          ; +1E its tick
TRACE_TICK_HI:  .res 1          ; +1F
NET_FRAMES:     .res 2          ; +20 our frame clock (the VBI stub)
FED_LO:         .res 1          ; +22 last tick fed (both bytes written
FED_HI:         .res 1          ; +23   before TICK moves: the rigs' clock)
SEED_LO:        .res 1          ; +24 START's seed
SEED_HI:        .res 1          ; +25
GATE_N:         .res 1          ; +26 gate entries, mod 256
CUR_BANK:       .res 1          ; +27 4 * the bank mapped now
PUMP_ST:        .res 1          ; +28 the pump's state
                                ; +29.. spare

        .segment "PVARS"        ; page 2, after the RAM stubs
FAR_TGT:        .res 2          ; FARCALL's target
FAR_A:          .res 1
VBI_BANK:       .res 1          ; scratch for the VBI stub (NMI only)
PUMP_BUSY:      .res 1          ; the pump is running (re-entry guard)
BIOS_VBI:       .res 2          ; the BIOS's own VVBLKI, for our screens
RNG_LO:         .res 1          ; the sim's stand-in for POKEY RANDOM
RNG_HI:         .res 1
RNDVAL:         .res 1
MB_SEQ:         .res 1          ; the transaction in flight
OPP_NAME:       .res 9          ; (the opponent-gone screen needs it)
FACE_PEND0:     .res 1          ; ticks since the logic asked for a new
FACE_PEND1:     .res 1          ;   facing ($FF: take the game's at tick 0)
PRB_MIN:        .res 1          ; the session's probe of the cart: a STATUS
PRB_AVG:        .res 1          ;   timed with the console spinning, in
PRB_MAX:        .res 1          ;   VCOUNT steps (2 scanlines), of 16

        .segment "RT"           ; $098A-$0AFF: set up after the game's clear
LOC_RING:       .res 16*REC_LEN         ; our input by (tick & 15) * 3
RMT_RING:       .res RING_N*REC_LEN     ; the peer's
RXACC:          .res 64         ; inbound byte stream, circular (& $3F)
TXQ:            .res 64         ; outbound byte stream, circular (& $3F)
CAP_DONE:       .res 1          ; this tick's input is captured and queued
POST_PEND:      .res 1          ; the gate owes the last tick its epilogue
CK_NEXT:        .res 1          ; next CRC part due (4 = complete, $FF void)
CAP_LO:         .res 1          ; the tick being captured (T + d)
CAP_HI:         .res 1
LS_WAIT0:       .res 2          ; NET_FRAMES when the gate started waiting
RX_WR:          .res 1          ; RXACC: the pump writes, parses, reads
RX_RD:          .res 1
TXQ_WR:         .res 1          ; TXQ: the gate writes, the pump reads
TXQ_RD:         .res 1
PUMP_N:         .res 1          ; bytes in the WRITE in flight
PUMP_T0:        .res 2          ; NET_FRAMES at launch
NAVAIL_LO:      .res 1
NAVAIL_HI:      .res 1
NGOT:           .res 1
NREQ:           .res 1
MB_OK:          .res 1
MB_ERR:         .res 1
MB_TMO_LO:      .res 1
MB_TMO_HI:      .res 1
MB_T0:          .res 1
MB_ABORT:       .res 1          ; session: * cancels a transaction
RS_R_LO:        .res 1
RS_R_HI:        .res 1
RS_POS_LO:      .res 1
RS_POS_HI:      .res 1
RS_N:           .res 1
RS_PTMO:        .res 1
RS_TO_LO:       .res 1
RS_TO_HI:       .res 1
RS_PUSHING:     .res 1          ; host: a push is streaming (RS_PUSH_STEP)
RS_ENDP:        .res 1          ; guest: END arrived; the gate rebases
RS_ASK:         .res 1          ; guest: a mismatch; the gate asks once
HOLD_ACK:       .res 1          ; guest: the gate is holding, chunks may land
CK_REG:         .res 1          ; the CRC fold's place: IMG_TBL offset,
CK_OFF:         .res 2          ;   and 16 bits into that region
PEER_CK:        .res 4          ; the peer's last CRC: tick lo/hi, crc lo/hi
ZP_T1:          .res 1          ; scratch (absolute: zero page is the game's)
ZP_T2:          .res 1
ZP_T3:          .res 1
ZP_T4:          .res 1
ZPSAVE:         .res 2          ; the borrowed ZP_PTR
GSAVE:          .res 4          ; the gate keeps ZP_T1..T4 for what it interrupts
PT1:            .res 1          ; the pump's own scratch
PSKIP:          .res 1          ; bytes still to drain of an unwanted frame
PSAVE:          .res 6          ; the pump borrows ZP_T1..T4 and ZP_PTR
PEER_CK_NEW:    .res 1          ; PEER_CK holds a CRC the gate has not seen
FOLD_N:         .res 2          ; IMG_FOLD's budget
TXQ_PW:         .res 1          ; TXQ: staged write index (the gate's)
TXQ_SX:         .res 1
; telemetry, per report window (TM_SEND): the gate's lead, the pump's
; transactions, the last PING's round trip
; (TM_LMIN..TM_SMAX go out in this order: keep it)
TM_LMIN:        .res 1          ; least and most RMT_WM - T at the gate
TM_LMAX:        .res 1          ;   (signed: -1 is a wait)
TM_RTT:         .res 1          ; frames from PING to PONG, the last one
TM_TX:          .res 1          ; transactions finished
TM_FAST:        .res 1          ;   of them, done by the next pump step
TM_SMAX:        .res 1          ; the most steps one took
PUMP_PN:        .res 1          ; steps the one in flight has taken
PING_T0:        .res 1          ; NET_FRAMES (low) when the PING was queued
PING_OUT:       .res 1          ; a PING is out

        .segment "TAILA"        ; $1AC6-$1AFF
FRMBUF:         .res 36         ; one extracted frame: [len][type][payload]
SEATREC:        .res 6          ; the tick's records: seat 0, seat 1
SYN_IRQST:      .res 1          ; what the game's input routines read
SYN_KBCODE:     .res 1
SYN_POT:        .res 4          ; POT0-3: P0 X/Y, P1 X/Y
SYN_TRIG:       .res 2          ; TRIG0-1
SYN_SINK:       .res 1          ; the game's IRQEN/CONSOL writes land here

        .segment "TAILB"        ; $1BC6-$1BFF
OWN_CRC:        .res 32         ; 8 records: tick_lo tick_hi crc_lo crc_hi
FUZ_LO:         .res 1          ; test builds: per-console input fuzz
FUZ_HI:         .res 1
FUZ2_LO:        .res 1          ; SOLO builds: the other seat's fuzz
FUZ2_HI:        .res 1
FUZ_CUR:        .res 6          ; current fuzz records, [0] ours, [3] seat 2
JIT_LO:         .res 1          ; det B: jitter stream
JIT_HI:         .res 1
STALL_CNT:      .res 1

        .segment "SES"          ; $1000: session only (the game rebuilds it)
UI_SCR:         .res 960        ; our text screen (40 x 24)
LOBBY_CACHE:    .res 73         ; count, then 8 x (name[8] status)
LOBBY_CNT:      .res 1
MENU_SEL:       .res 1
MENU_PREV:      .res 1
SES_TMR:        .res 2
SES_KEY:        .res 1          ; last keypad code (session), $FF none
SES_TRY:        .res 1
KEY_LAST_LO:    .res 1
NAME_BUF:       .res 9
NAME_LEN:       .res 1
UI_ROW:         .res 1
UI_COL:         .res 1
UI_PTRSAVE:     .res 2
TXBUF:          .res 80         ; the session's outbound frame
SRV_BUF_LEN = 80
SRV_BUF:        .res SRV_BUF_LEN ; the devicespec NET_OPEN uses
SRV_LOBBY:      .res 1          ; 1 = it came from the Lobby's appkey
SRXACC:         .res 128        ; the session's inbound stream (& $7F)
SFRM:           .res 80         ; one extracted frame (LOBBY: up to 75)
SRX_WR:         .res 1
SRX_RD:         .res 1
PRB_SUM:        .res 2          ; SES_PROBE's total and count
PRB_CNT:        .res 1
