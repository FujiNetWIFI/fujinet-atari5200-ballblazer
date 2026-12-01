; main.s -- the netcode for Ballblazer (Atari 5200) on the FujiNet cartridge:
; one assembly unit, linked by src/bb.cfg (with the relocated engine,
; build/engine.s, a second unit) into bank N, bank G's freed space and RAM.
; tools/build_rom.py splices it around the game and applies tools/patches.py.
;
; Build switches (-D):
;   BUILD_KIND  0 hook (local only, no network), 1 net, 2 solo
;   SOLO_DELAY  solo builds: the input delay d
;   FUZZ        inputs from in-console random streams (det, rig)
;   TRACE       every tick's whole-state checksum in STAT (det)
;   STALL_N     det B: N dropped logic frames every 64 ticks
;   JITTER      det B: a random delay after every feed
;   AUTO_JOIN   rig: challenge the first waiting player
;   GUEST_SEED  rig: per-console GUESTnn digits

        .setcpu "6502"

.ifndef FUZZ
FUZZ = 0
.endif
.ifndef TRACE
TRACE = 0
.endif
.ifndef STALL_N
STALL_N = 0
.endif
.ifndef JITTER
JITTER = 0
.endif
.ifndef AUTO_JOIN
AUTO_JOIN = 0
.endif

        .include "defs.inc"
        .include "vars.inc"

        .import ENG_AEB3, ENG_B239, ENG_B795, ENG_B7E7
        .import ENG_B5F9, ENG_B656, ENG_B673, ENG_B6A4, ENG_AFF2

        .segment "CODE"
        .include "bank.s"
        .include "boot.s"
        .include "netcode/lockstep.s"
        .include "netcode/image.inc"
        .include "netcode/resync.s"
        .include "netcode/pump.s"
        .include "netcode/mailbox.s"
        .include "netcode/session.s"
        .include "ui/text.s"

        .export RND_LDA, RND_LDY, RND_CMP
        .export NET_ENTRY, VBI_STUB, T_GATE, T_SOUND, T_SNDINIT, T_FIELD, T_CLEAR
        .export SYN_IRQST, SYN_KBCODE, SYN_POT, SYN_TRIG, SYN_SINK
        .export NET_GATE, PUMP_STEP, FARCALL, FAR_RET
