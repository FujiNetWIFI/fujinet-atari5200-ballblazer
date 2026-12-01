#!/usr/bin/env python3
"""engine_equiv.py -- the moved sound engine does what the original does.

    engine_equiv.py ROM32 RECORDS LBL

RECORDS is emu/engrec.lua's file: calls of the moved engine (in bank N, at
its new address) in a real run, each with the RAM it started from, the
stores and POKEY writes it made, and the random values it drew. For every
call, the ORIGINAL engine (the user's ROM, at $AEB3 / $B239) runs here on
the same RAM, reading POKEY RANDOM as the same sequence; its stores and
POKEY writes must be the moved engine's, value for value. Cells only the
netcode touches (the stack, the RANDOM stand-in's state, FARCALL's) are
left out of the comparison.
"""
import os, re, sys
sys.path.insert(0, os.path.dirname(__file__))
from m6502 import CPU

ENTRY = {0: 0xAEB3, 1: 0xB239}
LO, HI = 0xAEB3, 0xB9AD
# RAM pointer pairs the engine keeps into its own code and data: the music
# stream ($13DC), the end-of-stream vector ($13DE), and the zero-page copy
# it reads the stream through. The moved engine stores moved addresses in
# them, by design; they are compared as original addresses.
PTRS = [(0x13DC, 0x13DD), (0x13DE, 0x13DF), (0xFE, 0xFF)]


def labels(path):
    syms = {}
    for line in open(path):
        m = re.match(r"al\s+([0-9A-Fa-f]+)\s+\.(\S+)", line)
        if m:
            syms[m.group(2)] = int(m.group(1), 16)
    return syms


def records(path):
    d = open(path, 'rb').read()
    i, out = 0, []
    while i < len(d):
        if d[i:i + 1] != b'C':
            raise SystemExit("engine_equiv: bad record at %d" % i)
        kind = d[i + 1]
        ram = bytearray(d[i + 2:i + 2 + 0x4000])
        i += 2 + 0x4000
        writes, rnd = [], []
        while i < len(d) and d[i:i + 1] != b'E':
            t = d[i:i + 1]
            if t == b'W':
                writes.append((d[i + 1] | (d[i + 2] << 8), d[i + 3]))
                i += 4
            elif t == b'R':
                rnd.append(d[i + 1])
                i += 2
            else:
                raise SystemExit("engine_equiv: bad tag %r at %d" % (t, i))
        if i >= len(d):
            break                       # the run ended mid-call
        i += 1
        out.append((kind, ram, writes, rnd))
    return out


def to_orig(ram, delta):
    """Moved addresses in the pointer pairs back to original ones."""
    for lo, hi in PTRS:
        v = ram[lo] | (ram[hi] << 8)
        if LO + delta <= v <= HI + delta + 1:
            v -= delta
            ram[lo], ram[hi] = v & 0xFF, v >> 8


def replay(rom, kind, ram, rnd):
    mem = bytearray(0x10000)
    mem[0:0x4000] = ram
    mem[0x4000:0xC000] = rom
    writes, rq = [], list(rnd)

    def read(a):
        if a == 0xE80A:
            if not rq:
                raise RuntimeError("the original drew more random values")
            return rq.pop(0)
        if 0xC000 <= a < 0xF800:
            raise RuntimeError("a hardware read at $%04X" % a)
        return mem[a]

    def write(a, v):
        if 0x4000 <= a < 0xC000:
            raise RuntimeError("a store into the cart at $%04X" % a)
        if a < 0x4000 or 0xE800 <= a <= 0xE80F:
            writes.append((a, v))
        if a < 0x4000:
            mem[a] = v

    cpu = CPU(read, write)
    cpu.call(ENTRY[kind], sp=0xC0)
    return writes, len(rnd) - len(rq)


def main():
    rom = open(sys.argv[1], 'rb').read()
    syms = labels(sys.argv[3])
    skip = set(range(0x100, 0x200))      # the stack
    for name, n in (("RNG_LO", 3), ("FAR_TGT", 2), ("FAR_A", 1), ("CUR_BANK", 1)):
        if name in syms:
            skip.update(range(syms[name], syms[name] + n))
    delta = syms["ENG_AEB3"] - LO
    recs = records(sys.argv[2])
    if not recs:
        sys.exit("engine_equiv: FAIL -- no calls recorded")
    bad, kinds, nw = 0, {0: 0, 1: 0}, 0
    for k, (kind, ram, mw, rnd) in enumerate(recs):
        kinds[kind] += 1
        start = bytearray(ram)
        to_orig(start, delta)
        try:
            ow, used = replay(rom, kind, bytearray(start), rnd)
        except RuntimeError as e:
            print("engine_equiv: call %d: the original %s" % (k, e))
            bad += 1
            continue

        def after(ws, moved):
            m = bytearray(ram if moved else start)
            touched = set()
            for a, v in ws:
                if a < 0x4000:
                    m[a] = v
                    touched.add(a)
            if moved:
                to_orig(m, delta)
            return m, touched
        am, tm = after(mw, True)
        ao, to = after(ow, False)
        cells = sorted((tm | to) - skip)
        fm = {a: am[a] for a in cells}
        fo = {a: ao[a] for a in cells}
        pm = [(a, v) for a, v in mw if a >= 0xE800]
        po = [(a, v) for a, v in ow if a >= 0xE800]
        nw += len(fo)
        if pm != po or fm != fo or used != len(rnd):
            bad += 1
            if bad <= 5:
                print("engine_equiv: call %d (kind %d) differs" % (k, kind))
                if pm != po:
                    print("  POKEY moved %s" % pm[:12])
                    print("  POKEY orig  %s" % po[:12])
                diff = sorted(set(fm) | set(fo))
                diff = [a for a in diff if fm.get(a) != fo.get(a)]
                for a in diff[:10]:
                    print("  $%04X moved %s orig %s" % (a, fm.get(a), fo.get(a)))
                if used != len(rnd):
                    print("  random values: moved %d, original %d" % (len(rnd), used))
    print("engine_equiv: %d calls (%d per-frame, %d init), %d RAM cells compared"
          % (len(recs), kinds[0], kinds[1], nw))
    if bad:
        sys.exit("engine_equiv: FAIL -- %d calls differ" % bad)
    print("engine_equiv: PASS -- the moved engine writes what the original writes, every call")


if __name__ == '__main__':
    main()
