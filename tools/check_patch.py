#!/usr/bin/env python3
"""check_patch.py -- every change to the game is declared.

    check_patch.py ROM32 IMG128

Bank 3 (G) may differ from the original only at tools/patches.py sites, in
the space the moved engine left ($AEB3-$B9AD) and in the mailbox arena
($B000-$B7FF). Banks 1 and 2 must equal G. Bank 0 (N) may differ from G
only in its holes (src/bb.cfg N1..N6) and COMMON.
"""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from patches import PATCHES
from build_rom import AREAS, G_FREED, ARENA, WIN, BANK


def main():
    orig = open(sys.argv[1], 'rb').read()
    img = open(sys.argv[2], 'rb').read()
    n, g = img[:BANK], img[3 * BANK:]
    ok = set()
    for addr, old, new, why in PATCHES:
        ok.update(range(addr, addr + len(old.split())))
    for lo, hi in G_FREED + [ARENA]:
        ok.update(range(lo, hi + 1))
    bad = [a for a in range(WIN, WIN + BANK) if g[a - WIN] != orig[a - WIN] and a not in ok]
    if bad:
        sys.exit("check_patch: FAIL -- G differs undeclared at " +
                 " ".join("$%04X" % a for a in bad[:16]))
    for b in (1, 2):
        if img[b * BANK:(b + 1) * BANK] != g:
            sys.exit("check_patch: FAIL -- bank %d is not a copy of G" % b)
    holes = set()
    for name, start, size, banks in AREAS:
        if 'N' in banks:
            holes.update(range(start, start + size))
    bad = [a for a in range(WIN, WIN + BANK) if n[a - WIN] != g[a - WIN] and a not in holes]
    if bad:
        sys.exit("check_patch: FAIL -- N differs from G outside its holes at " +
                 " ".join("$%04X" % a for a in bad[:16]))
    nd = sum(1 for a in range(WIN, WIN + BANK) if g[a - WIN] != orig[a - WIN])
    print("check_patch: OK -- %d patch sites, G differs from the original in %d bytes"
          % (len(PATCHES), nd))


if __name__ == '__main__':
    main()
