#!/usr/bin/env python3
"""m0_report.py -- read emu/profile.lua's output, print the M0 findings.

    m0_report.py build/prof.txt [--json build/m0.json]

Sections:
  ticks      logic frames, where they ran, dropped/deferred VBIs, cycles
  hazards    cells the logic (L) reads that something else (R/V/D) writes
  shared     cells both L and R/V/D write
  free       RAM never written or read after boot (ranges >= 4 bytes)
  ncore      cart bytes the DLIs read, plus ANTIC's sources (CHBASE, LMS)
  cart       cart reads by context, as ranges
  facing     $11->$0C / $25->$20 commit lag
  cartw      the game's stores into cart space
"""
import json, re, sys
from collections import defaultdict

CTX = "BSRLVDIA"


def parse(path):
    d = dict(W={}, WP=defaultdict(dict), R={}, RP={}, C={}, CW=[], CHB={}, LMS={},
             TICK=None, CYC={}, FACE=[], SPLOW=None, A1=[], INIT=None)
    for line in open(path, errors="replace"):
        t = line.split()
        if not t:
            continue
        k = t[0]
        if k in ("W", "R") and len(t) >= 2 and re.fullmatch(r"[0-9A-F]{4}", t[1]):
            e = {}
            for kv in t[2:]:
                c, n = kv.split("*")
                e[c] = int(n)
            d[k][int(t[1], 16)] = e
        elif k == "WP":
            d["WP"][int(t[1], 16)][t[2]] = [int(x, 16) for x in t[3:]]
        elif k == "RP":
            d["RP"][int(t[1], 16)] = [int(x, 16) for x in t[3:]]
        elif k == "C" and len(t) >= 2 and t[1] in CTX:
            s = set()
            for rg in t[2:]:
                lo, hi = (int(x, 16) for x in rg.split("-"))
                s.update(range(lo, hi + 1))
            d["C"][t[1]] = s
        elif k == "CW":
            d["CW"].append((int(t[1], 16), int(t[2], 16), int(t[3])))
        elif k == "CHBASE":
            d["CHB"][int(t[1], 16)] = int(t[2])
        elif k == "LMS":
            d["LMS"][int(t[1], 16)] = int(t[2])
        elif k == "TICK":
            d["TICK"] = line.strip()
        elif k == "CYC":
            for kv in t[1:]:
                c, n = kv.split("*")
                d["CYC"][int(c[:-1])] = int(n)
        elif k == "FACE":
            d["FACE"].append((t[1], int(t[2]), int(t[3]), int(t[4])))
        elif k == "SPLOW":
            d["SPLOW"] = line.strip()
        elif k == "A1":
            d["A1"].append(line.strip())
        elif k == "INIT":
            d["INIT"] = line.strip()
    return d


def ranges(addrs):
    out, lo, hi = [], None, None
    for a in sorted(addrs):
        if lo is not None and a == hi + 1:
            hi = a
            continue
        if lo is not None:
            out.append((lo, hi))
        lo = hi = a
    if lo is not None:
        out.append((lo, hi))
    return out


def fmt(rs):
    return " ".join("%04X" % lo if lo == hi else "%04X-%04X" % (lo, hi) for lo, hi in rs)


def ctxs(e, skip="B"):
    return "".join(c for c in CTX if c in e and c not in skip)


def main():
    d = parse(sys.argv[1])
    out = {}
    print("== ticks")
    print(d["INIT"])
    print(d["TICK"])
    if d["CYC"]:
        tot = sum(d["CYC"].values())
        acc, pct = 0, {}
        for c in sorted(d["CYC"]):
            acc += d["CYC"][c]
            for p in (50, 90, 99, 100):
                if p not in pct and acc * 100 >= p * tot:
                    pct[p] = c
        print("logic cycles (k): p50 %d  p90 %d  p99 %d  max %d   (frame = 29.9k)" %
              (pct[50], pct[90], pct[99], pct[100]))
    print(d["SPLOW"])

    print("\n== hazards: L reads cells written by R/V/D (S = init, listed apart)")
    haz = []
    for a, r in sorted(d["R"].items()):
        if "L" not in r:
            continue
        w = d["W"].get(a, {})
        other = ctxs(w, skip="BLS")
        if other:
            wp = " ".join("%s:%s" % (c, ",".join("%04X" % p for p in d["WP"][a].get(c, [])))
                          for c in other)
            if "S" in w:
                wp += " (+init)"
            rp = ",".join("%04X" % p for p in d["RP"].get(a, []))
            haz.append(a)
            print("  %04X  written by %-4s (L too: %s)  writers %s  L readers %s" %
                  (a, other, "yes" if "L" in w else "no", wp, rp))
    out["hazards"] = haz

    print("\n== shared writes: L and R/V/D both write")
    for a, w in sorted(d["W"].items()):
        if "L" in w and ctxs(w, skip="BLS") and a not in haz and not (0x100 <= a < 0x200):
            print("  %04X  %s" % (a, ctxs(w)))

    print("\n== free RAM after boot (no R/L/V/D write, no read at all but boot; >= 4 bytes)")
    used = set()
    for a, e in d["W"].items():
        if ctxs(e, skip="BS"):
            used.add(a)
    for a, e in d["R"].items():
        if ctxs(e, skip="B"):
            used.add(a)
    free = [a for a in range(0x0000, 0x4000) if a not in used and not (0x100 <= a < 0x200)]
    fr = [(lo, hi) for lo, hi in ranges(free) if hi - lo + 1 >= 4]
    tot = 0
    for lo, hi in fr:
        tot += hi - lo + 1
    print("  zero page never touched:", fmt([r for r in ranges(free) if r[1] < 0x100]))
    print("  %d bytes in %d ranges:" % (tot, len(fr)))
    print("  " + fmt(fr))
    out["free"] = fr

    print("\n== N-identical set: cart bytes read in DLI context, plus ANTIC sources")
    dset = set(d["C"].get("D", set())) | set(d["C"].get("A", set()))
    anset = set()
    for v in d["CHB"]:
        base = v << 8
        anset.update(range(base, base + 0x400))
    for a in d["LMS"]:
        anset.update(range(a, a + 48))
    anset = {a for a in anset if 0x4000 <= a < 0xC000}
    print("  D+ANTIC   %5d bytes: %s" % (len(dset), fmt(ranges(dset))))
    print("  CHBASE    %s" % " ".join("%02X*%d" % kv for kv in sorted(d["CHB"].items())))
    print("  LMS       %s" % " ".join("%04X*%d" % kv for kv in sorted(d["LMS"].items())))
    core = dset | anset
    print("  core      %5d bytes (%d ranges)" % (len(core), len(ranges(core))))
    out["ncore"] = ranges(core)

    print("\n== cart reads by context")
    for c in CTX:
        s = d["C"].get(c)
        if s:
            print("  %s %5d bytes: %s" % (c, len(s), fmt(ranges(s))[:600]))
    blk = set(range(0xAEB3, 0xB9AB))
    for c in CTX:
        s = d["C"].get(c, set())
        hit = s & blk
        if hit:
            print("  %s reads the relocation block $AEB3-$B9AA: %s" % (c, fmt(ranges(hit))[:300]))

    print("\n== facing commit (ctx, frames, ticks: count)")
    for c, fr_, tk, n in sorted(d["FACE"], key=lambda x: (x[0], x[1], x[2])):
        print("  %s  %3d frames %3d ticks : %d" % (c, fr_, tk, n))

    print("\n== stores into cart space (pc: pages)")
    by = defaultdict(set)
    for pc, page, n in d["CW"]:
        by[pc].add(page >> 8)
    for pc, pages in sorted(by.items()):
        print("  %04X: %d pages %02X-%02X%s" % (pc, len(pages), min(pages), max(pages),
              "  (hits $B0-$B7!)" if pages & set(range(0xB0, 0xB8)) else ""))

    print("\n== state timeline (first 40)")
    for l in d["A1"][:40]:
        print("  " + l)
    if len(sys.argv) > 3 and sys.argv[2] == "--json":
        json.dump(out, open(sys.argv[3], "w"))


if __name__ == "__main__":
    main()
