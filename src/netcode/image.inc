; image.inc -- what the CRC covers and what a resync replaces.
;
; The sim's state is what the logic frame writes and nothing else does
; (emu/profile.lua's write map, tools/simcells.py -> gen/simcells.inc): its
; zero page, the per-player and sound blocks, the status line it prints,
; the few field cells it draws itself; plus ours that the sim reads: the
; RANDOM stand-in and the view-facing commit counters. Never the renderer's
; or the DLIs' cells ($0C/$20 among them), nor the netcode's.
; The screens are drawn from that state every frame: a resync carries
; none of them.

        .include "gen/simcells.inc"

        .segment "RODATA"
; IMG_TBL: address, count (16 bits); a count of 0 ends it. The image is the
; regions end to end; a STATE chunk never crosses one.
IMG_TBL:
        SIM_TABLE
        .word   RNG_LO, 3       ; RNG_LO, RNG_HI, RNDVAL
        .word   FACE_PEND0, 2
        .word   0, 0
        .segment "CODE"
IMG_TOTAL       = SIM_BYTES + 3 + 2
CK_STEP         = (IMG_TOTAL + CK_SLICES - 1) / CK_SLICES
RS_CHUNK        = 24            ; data bytes per STATE frame (len = n + 3)
