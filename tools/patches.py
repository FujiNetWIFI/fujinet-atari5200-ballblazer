"""patches.py -- every byte of Ballblazer the netplay image changes.

(address, original bytes, new bytes, why). New bytes are hex bytes or
symbols from the netcode's label file: NAME (two bytes, lo hi), <NAME,
>NAME, NAME+n. tools/build_rom.py refuses a site whose original bytes do
not match; tools/check_patch.py fails on any change not declared here.
"""

FACE0, FACE1 = 'E0', 'F0'      # SIM_FACE0/1 (defs.inc): the logic's facing

PATCHES = [
    # ---- the tick: the logic frame's first four bytes call the gate
    (0x4CD6, 'E6 B6 A9 00', '20 T_GATE EA', 'inc $B6 / lda #0 -> jsr T_GATE: drop or run tick T'),
    # ---- the VBI: the stub pumps the network, then runs the game's own
    (0x4C9E, 'BB', '<VBI_STUB', 'VVBLKI := VBI_STUB, not $4CBB (low)'),
    (0x4CA3, '4C', '>VBI_STUB', 'VVBLKI := VBI_STUB, not $4CBB (high)'),
    # ---- the intro hands over to the session, not the game
    (0xBD9A, '4C 00 4C', '4C NET_ENTRY', 'jmp $4C00 -> jmp NET_ENTRY'),
    # ---- the moved engine ($AEB3-$B9AD left the mailbox arena for bank N)
    (0x4E2A, '20 B3 AE', '20 T_SOUND', 'sound, once a logic frame'),
    (0x4C3D, '20 39 B2', '20 T_SNDINIT', 'sound init'),
    (0x4D8A, '20 39 B2', '20 T_SNDINIT', 'sound init'),
    (0x4F1D, '4C 39 B2', '4C T_SNDINIT', 'sound init (tail call)'),
    (0x4C1E, '20 95 B7', '20 T_CLEAR', 'RAM clear, then the netcode re-arms'),
    (0x56D3, '20 E7 B7', '20 T_FIELD', 'field rows'),
    (0xADBF, 'F9', '<ENG_B5F9', 'music stream pointer (low)'),
    (0xADC4, 'B5', '>ENG_B5F9', 'music stream pointer (high)'),
    (0xADCC, '56', '<ENG_B656', 'music stream pointer (low)'),
    (0xADD1, 'B6', '>ENG_B656', 'music stream pointer (high)'),
    (0xADD9, '73', '<ENG_B673', 'music stream pointer (low)'),
    (0xADDE, 'B6', '>ENG_B673', 'music stream pointer (high)'),
    (0xADE6, 'A4', '<ENG_B6A4', 'music stream pointer (low)'),
    (0xADEB, 'B6', '>ENG_B6A4', 'music stream pointer (high)'),
    (0xADF0, 'F2', '<ENG_AFF2', 'end-of-stream vector $13DE (low)'),
    (0xADF5, 'AF', '>ENG_AFF2', 'end-of-stream vector $13DE (high)'),
    # ---- POKEY RANDOM: the sim's generator instead ($4CB6 seeds the
    # renderer's $B5 only and stays)
    (0x4CB1, 'AD 0A E8', '20 RND_LDA', 'seeds $B6: P0/P1 order'),
    (0x4D13, 'AD 0A E8', '20 RND_LDA', 'screen saver colour (leaves $FF)'),
    (0x4D21, 'AD 0A E8', '20 RND_LDA', 'screen saver colour (leaves $FF)'),
    (0x5251, 'AD 0A E8', '20 RND_LDA', 'serve side'),
    (0x52AC, 'AD 0A E8', '20 RND_LDA', 'ball launch'),
    (0xAC18, 'AD 0A E8', '20 RND_LDA', 'droid AI'),
    (0xAC21, 'AC 0A E8', '20 RND_LDY', 'droid AI'),
    (0xBA2E, 'AD 0A E8', '20 RND_LDA', 'demo droid levels'),
    (0xBA3A, 'AD 0A E8', '20 RND_LDA', 'demo'),
    (0xBA44, 'AD 0A E8', '20 RND_LDA', 'demo'),
    (0xBA55, 'AD 0A E8', '20 RND_LDA', 'demo'),
    (0xBA61, 'AD 0A E8', '20 RND_LDA', 'demo'),
    (0xBA6B, 'AD 0A E8', '20 RND_LDA', 'demo'),
    # ---- inputs: the game's own routines read the gate's registers
    (0xB9B6, '2C 0E E8', '2C SYN_IRQST', 'bit IRQST: key and top button'),
    (0xB9B9, '8D 0E E8', '8D SYN_SINK', 'sta IRQEN: the capture re-arms POKEY'),
    (0xB9CD, 'AD 09 E8', 'AD SYN_KBCODE', 'lda KBCODE'),
    (0xB9D8, '8D 1F C0', '8D SYN_SINK', 'sta CONSOL: the capture owns the keypad select'),
    (0xB9EE, '8D 0E E8', '8D SYN_SINK', 'sta IRQEN'),
    (0xBB6E, 'AC 00 E8', 'AC SYN_POT', 'ldy POT0'),
    (0xBB97, 'AC 01 E8', 'AC SYN_POT+1', 'ldy POT1'),
    (0xBBFF, 'AC 02 E8', 'AC SYN_POT+2', 'ldy POT2'),
    (0xBC28, 'AC 03 E8', 'AC SYN_POT+3', 'ldy POT3'),
    (0xBBD0, 'AE 10 C0', 'AE SYN_TRIG', 'ldx TRIG0'),
    (0xBC61, 'AE 11 C0', 'AE SYN_TRIG+1', 'ldx TRIG1'),
    # ---- the view facing: the logic steers by the gate's copies; the DLIs
    # keep $0C/$20 for the renderer and no longer count view changes
    (0x5489, '0C', FACE0, 'lda $0C (serve)'),
    (0x5594, '20', FACE1, 'lda $20 (serve)'),
    (0x96BA, '0C', FACE0, 'lda $0C'),
    (0x96D4, '20', FACE1, 'lda $20'),
    (0x9D45, '0C', FACE0, 'lda $0C'),
    (0x9D5D, '0C', FACE0, 'lda $0C'),
    (0x9DB7, '20', FACE1, 'lda $20'),
    (0x9DCF, '20', FACE1, 'lda $20'),
    (0x9DDD, '0C', FACE0, 'adc $0C'),
    (0x9DDF, '0C', FACE0, 'adc $0C'),
    (0x9E2E, '20', FACE1, 'adc $20'),
    (0x9E30, '20', FACE1, 'adc $20'),
    (0x9288, 'C6 B7', '24 B7', 'dec $B7 -> bit $B7: the gate counts view changes'),
    (0x94CF, 'C6 B7', '24 B7', 'dec $B7 -> bit $B7'),
    # ---- leftover debug stores into cart space: on a claimed cart they
    # would sweep the mailbox's hotspots and the bank switches
    (0x5E16, '81 EE', 'EA EA', 'sta ($EE,x) into $4000-$BFFF'),
    (0x62A8, '81 EE', 'EA EA', 'sta ($EE,x) into $4000-$BFFF'),
    (0xAAA6, '91 FE', 'EA EA', 'sta ($FE),y into $4000-$BFFF'),
    # ---- the claim: a Super Cart (kind 3 + 1) that talks to the FujiNet
    (0xBFE0, 'FF FF FF FF FF FF FF', '46 55 4A 49 01 04 00', '"FUJI", claim 1, Super Cart'),
    (0xBFE7, 'FF', '02', 'the 2-port BIOS on a PAL GTIA'),
]
