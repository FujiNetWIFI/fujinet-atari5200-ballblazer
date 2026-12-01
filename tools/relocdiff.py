#!/usr/bin/env python3
"""relocdiff.py -- prove the relocatable engine source is the original.

    relocdiff.py ROM32 ENGINE_STOCK.s BUILD_DIR

1. Assembled at $AEB3 it must equal ROM[$AEB3..$B9AD] byte for byte.
2. Assembled at a second base, every byte that differs must be the operand
   of an absolute instruction or a declared immediate (relocate.IMM); the
   list is printed, and anything else fails.
"""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import relocate

LO, HI = relocate.LO, relocate.HI
CFG = """MEMORY { M: start = $%04X, size = $%04X, file = %%O; }
SEGMENTS { ENGINE: load = M, type = ro; }
"""


def assemble(src, base, bdir, tag):
    cfg = os.path.join(bdir, "reloc_%s.cfg" % tag)
    obj = os.path.join(bdir, "reloc_%s.o" % tag)
    out = os.path.join(bdir, "reloc_%s.bin" % tag)
    open(cfg, "w").write(CFG % (base, HI - LO + 1))
    subprocess.run(["ca65", "-o", obj, src], check=True)
    subprocess.run(["ld65", "-C", cfg, "-o", out, obj], check=True)
    return open(out, "rb").read()


def main():
    rom, src, bdir = sys.argv[1:4]
    d = open(rom, "rb").read()
    orig = d[LO - 0x4000:HI - 0x4000 + 1]
    a = assemble(src, LO, bdir, "a")
    if a != orig:
        bad = [i for i in range(len(orig)) if a[i] != orig[i]]
        sys.exit("relocdiff: FAIL -- at $%04X the source assembles to %d differing bytes, first $%04X"
                 % (LO, len(bad), LO + bad[0]))
    print("relocdiff: assembled at $%04X = original (%d bytes)" % (LO, len(orig)))
    base2 = 0x6000
    b = assemble(src, base2, bdir, "b")
    delta = base2 - LO
    imm = {lo for lo, _, _ in relocate.IMM} | {hi for _, hi, _ in relocate.IMM}
    diffs = [i for i in range(len(a)) if a[i] != b[i]]
    ok, bad = 0, []
    i = 0
    while i < len(diffs):
        p = LO + diffs[i]
        if p in imm:
            ok += 1; i += 1; continue
        # an absolute operand: the opcode sits one or two bytes before; the
        # 16-bit value there must be the original +delta
        for k in (1, 2):
            q = diffs[i] - k
            if q < 0:
                continue
            w0 = a[q + 1] | (a[q + 2] << 8)
            w1 = b[q + 1] | (b[q + 2] << 8)
            if (w1 - w0) & 0xFFFF == delta & 0xFFFF and LO <= w0 <= HI:
                ok += 1
                # skip the operand's other byte if it changed too
                i += 1
                if i < len(diffs) and diffs[i] == q + 2 and k == 1:
                    i += 1
                break
        else:
            bad.append(p); i += 1
    print("relocdiff: %d relocated operands/immediates, %d unexplained" % (ok, len(bad)))
    if bad:
        sys.exit("relocdiff: FAIL -- unexplained changes at " + " ".join("$%04X" % x for x in bad))


if __name__ == "__main__":
    main()
