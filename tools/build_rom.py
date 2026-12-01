#!/usr/bin/env python3
"""build_rom.py -- the 128K FujiNet image of Ballblazer.

    build_rom.py ROM32 NET.bin NET.lbl NET.map OUT.a52   the netplay image
    build_rom.py --org ROM32 OUT128                     stock in all four
                                                        banks, unclaimed
    build_rom.py --split IMG128 OUT32                   bank 3 back out

A Super Cart maps one 32K bank at $4000-$BFFF; bank n is file[n*32K:...];
power-on is the last bank. The image:

    bank 0  N: patched G with its holes holding the netcode, the session
            and the moved engine (src/bb.cfg: N1..N6), COMMON at $AEB3
    bank 1  a copy of G      bank 2  a copy of G   (a stray switch is
                                                    harmless)
    bank 3  G: the game, patched (tools/patches.py), GCODE in $B800-$B9AD
            and COMMON at $AEB3 where the moved engine was; the claim at
            $BFE0

NET.bin is ld65's output (src/bb.cfg): GFREE, COMM, N1, N2, N3, N4, N6 end
to end, each filled to its size. Only the bytes the map says a segment
uses are spliced, so the rest of each hole keeps the game's own bytes.
"""
import hashlib, os, re, sys
sys.path.insert(0, os.path.dirname(__file__))
from patches import PATCHES

SHA1 = '1dfd9cb5eb608590c84e14376291f8c02fb1ab93'
BANK = 0x8000
WIN = 0x4000
# the memory areas of src/bb.cfg in file order: name, start, size, banks
AREAS = [
    ('GFREE', 0xB800, 0x01AE, 'G'),
    ('COMM',  0xAEB3, 0x014D, 'GN'),
    ('N1',    0x4C01, 0x0D9A, 'N'),
    ('N2',    0x59BA, 0x0473, 'N'),
    ('N3',    0x5E4C, 0x1AB4, 'N'),
    ('N4',    0x95DB, 0x17D7, 'N'),
    ('N6',    0xB800, 0x07C0, 'N'),
]
# the space the moved engine left in G: cleared, then GCODE/COMMON go in
G_FREED = [(0xAEB3, 0xB9AD)]
ARENA = (0xB000, 0xB7FF)


def off(a):
    return a - WIN


def load_orig(path):
    d = open(path, 'rb').read()
    if len(d) != BANK or hashlib.sha1(d).hexdigest() != SHA1:
        sys.exit("build_rom: %s is not Ballblazer (sha1 %s)" % (path, SHA1))
    return d


def labels(path):
    syms = {}
    for line in open(path):
        m = re.match(r"al\s+([0-9A-Fa-f]+)\s+\.(\S+)", line)
        if m:
            syms[m.group(2)] = int(m.group(1), 16)
    return syms


def segments(mappath):
    """ld65 map: segment name -> (start, end) for every loaded segment."""
    segs, on = {}, False
    for line in open(mappath):
        if line.startswith('Segment list:'):
            on = True
            continue
        if on:
            m = re.match(r"(\S+)\s+([0-9A-F]{6})\s+([0-9A-F]{6})\s+([0-9A-F]{6})", line)
            if m:
                segs[m.group(1)] = (int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16))
            elif segs and not line.strip():
                break
    return segs


def value(spec, syms):
    m = re.fullmatch(r"([<>]?)([A-Za-z_][A-Za-z0-9_]*)(?:\+(\d+))?", spec)
    if not m:
        sys.exit("build_rom: bad patch spec %r" % spec)
    if m.group(2) not in syms:
        sys.exit("build_rom: patch symbol %s not in the label file" % m.group(2))
    v = syms[m.group(2)] + int(m.group(3) or 0)
    if m.group(1) == '<':
        return [v & 0xFF]
    if m.group(1) == '>':
        return [v >> 8]
    return [v & 0xFF, v >> 8]


def new_bytes(spec, syms):
    out = []
    for tok in spec.split():
        if re.fullmatch(r"[0-9A-Fa-f]{2}", tok):
            out.append(int(tok, 16))
        else:
            out += value(tok, syms)
    return out


def patch(orig, syms):
    g = bytearray(orig)
    skip = {int(x, 16) for x in os.environ.get('PATCH_SKIP', '').split(',') if x}
    for addr, old, new, why in PATCHES:
        if addr in skip:
            continue
        ob = bytes(int(x, 16) for x in old.split())
        nb = new_bytes(new, syms)
        if len(ob) != len(nb):
            sys.exit("build_rom: patch $%04X changes size (%s)" % (addr, why))
        if g[off(addr):off(addr) + len(ob)] != ob:
            sys.exit("build_rom: patch $%04X: the ROM holds %s, not %s" %
                     (addr, g[off(addr):off(addr) + len(ob)].hex(' '), old))
        g[off(addr):off(addr) + len(ob)] = bytes(nb)
    return g


def build(orig, net, syms, segs):
    want = sum(a[2] for a in AREAS)
    if len(net) != want:
        sys.exit("build_rom: netcode is %d bytes, expected %d" % (len(net), want))
    g = patch(orig, syms)
    for lo, hi in G_FREED:
        g[off(lo):off(hi) + 1] = b'\xFF' * (hi - lo + 1)
    g[off(ARENA[0]):off(ARENA[1]) + 1] = b'\xFF' * (ARENA[1] - ARENA[0] + 1)
    n = bytearray(g)
    # G's areas (GFREE, COMM) go in whole: the freed space is ours. N's holes
    # take only the bytes each segment uses (by the map), so the rest of a
    # hole keeps the game's own bytes, as G has them.
    pos, used = 0, []
    for name, start, size, banks in AREAS:
        data = net[pos:pos + size]
        if 'G' in banks:
            g[off(start):off(start) + size] = data
            if 'N' in banks:
                n[off(start):off(start) + size] = data
            used.append((name, name, start, start + size - 1))
        else:
            for seg, (s, e, sz) in segs.items():
                if sz and start <= s and e < start + size:
                    n[off(s):off(e) + 1] = data[s - start:e - start + 1]
                    used.append((seg, name, s, e))
        pos += size
    return n, g, used


def main():
    a = sys.argv[1:]
    if a and a[0] == '--org':
        orig = load_orig(a[1])
        open(a[2], 'wb').write(orig * 4)
        return
    if a and a[0] == '--split':
        img = open(a[1], 'rb').read()
        if len(img) != 4 * BANK:
            sys.exit("build_rom: %s is not 128K" % a[1])
        open(a[2], 'wb').write(img[3 * BANK:])
        return
    if len(a) != 5:
        sys.exit(__doc__)
    orig = load_orig(a[0])
    net = open(a[1], 'rb').read()
    syms = labels(a[2])
    segs = segments(a[3])
    n, g, used = build(orig, net, syms, segs)
    open(a[4], 'wb').write(bytes(n) + bytes(g) + bytes(g) + bytes(g))
    if os.environ.get('VERBOSE'):
        for seg, area, s, e in used:
            print("  %-8s %-5s $%04X-$%04X %5d" % (seg, area, s, e, e - s + 1))


if __name__ == '__main__':
    main()
