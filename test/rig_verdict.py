#!/usr/bin/env python3
"""rig_verdict.py RIGDIR MODE LEAVE_MODE -- judge a run of test/run_rig.sh."""
import re, sys

rig, mode, leave = sys.argv[1], sys.argv[2], sys.argv[3]


def console(n):
    s = open("%s/c%d.out" % (rig, n)).read()
    finals = re.findall(r"^FINAL t=([\d.]+) tick=(\d+) (.*)$", s, re.M)
    stats = re.findall(r"^STAT t=([\d.]+) tick=(\d+) (.*)$", s, re.M)
    last = finals[-1] if finals else (stats[-1] if stats else None)
    st = {}
    if last:
        kv = last[2].split(" | ")[0].split()
        st = {}
        for x in kv:
            k, v = x.split("=", 1)
            if k in ("GUARD", "LAG", "ALAG"):
                st[k] = int(v)
            elif k == "SCORE":
                st[k] = v
            else:
                try:
                    st[k] = int(v, 16)
                except ValueError:
                    pass
        st["tick"] = int(last[1])
        st["line"] = last[2]
    st["final"] = bool(finals)
    st["match"] = bool(re.search(r"^MATCH", s, re.M))
    st["poke"] = re.search(r"^POKE .*", s, re.M)
    st["screen"] = "\n".join(re.findall(r"^SCR\s+\d+ (.*)$", s, re.M))
    st["sim"] = {int(t): h for t, h in re.findall(r"^SIM (\d+) (\S+)$", s, re.M)}
    # the tick rate: (t, tick, NET_FRAMES) from every STAT line
    st["rate"] = [(float(t), int(tk), int(nf)) for t, tk, nf in
                  re.findall(r"^(?:STAT|FINAL) t=([\d.]+) tick=(\d+) NFR=(\d+)", s, re.M)]
    st["match_t"] = float(re.search(r"^MATCH t=([\d.]+)", s, re.M).group(1)) if st["match"] else None
    st["opt"] = re.findall(r"^OPT tick (\d+) min/cur/droid0/droid1 (.*)$", s, re.M)
    st["a1"] = re.findall(r"^A1 tick (\d+) (\w\w) score (\S+)$", s, re.M)
    return st


c1, c2 = console(1), console(2)
srv = open(rig + "/server.log").read()
fails = []


def need(cond, msg):
    if not cond:
        fails.append(msg)


matches = re.findall(r"match: host (\S+) vs guest (\S+)", srv)
mism = re.findall(r"CRC MISMATCH tick (\d+)", srv)
oks = [(m.start(), int(m.group(1)), int(m.group(2)))
       for m in re.finditer(r"crc ok through tick (\d+) \((\d+) pairs\)", srv)]
print("rig: relay: %d match(es) %s, %d CRC mismatch(es), last ok: %s" % (
    len(matches), matches[:1], len(mism), oks[-1][1:] if oks else None))
for n, c in (1, c1), (2, c2):
    keys = ("ACTIVE", "ROLE", "DROPPED", "WHY", "PSCR", "SLIP", "REJ", "TMO",
            "ERR", "MIS", "RSY", "HLD", "STL", "LEAD", "POLL", "A1", "GUARD", "LAG", "ALAG")
    print("rig: console %d: match=%s tick=%s %s" % (n, c["match"], c.get("tick"),
          " ".join("%s=%d" % (k, c[k]) for k in keys if k in c)))
    if "line" in c:
        print("rig:   " + c["line"].split(" | ", 1)[-1])

common = sorted(set(c1["sim"]) & set(c2["sim"]))
diff = [t for t in common if c1["sim"][t] != c2["sim"][t]]
print("rig: SIM hashes: %d common ticks, %d differ%s" % (
    len(common), len(diff), (" (first %d)" % diff[0]) if diff else ""))

need(len(matches) >= 1, "the relay never matched the two consoles")
need("RIGONE" in srv, "console 1 never said hello as RIGONE (username appkey)")
need(c1["match"] and c2["match"], "a console never reached the match")
diag = lambda c: sum(c.get(k, 0) for k in ("SLIP", "REJ", "TMO", "ERR"))
for n, c in (1, c1), (2, c2):
    if c.get("GUARD", -1) > 0:
        need(False, "console %d: the cart guard saw %d violations" % (n, c["GUARD"]))
    if c.get("LAG", -1) > 0:
        need(False, "console %d: %d CPU reads of the cart came back stale (CARTLAG)" % (n, c["LAG"]))
    if c.get("ALAG", -1) > 0:
        print("rig: console %d: %d ANTIC fetches came back stale (cosmetic, firmware before #2563)"
              % (n, c["ALAG"]))

def rate(c, settle=20.0, tail=15.0):
    """ticks/s and dropped VBIs/min after the match has run `settle` s, up to
    `tail` s before the end (the first console to reach RIG_SECS quits a few
    seconds before the other, which then waits on inputs that never come)"""
    end = min(p[0] for p in c1["rate"][-1:] + c2["rate"][-1:]) - tail
    pts = [p for p in c["rate"] if c["match_t"] is not None and c["match_t"] + settle <= p[0] <= end]
    if len(pts) < 2:
        return None, None
    (t0, k0, f0), (t1, k1, f1) = pts[0], pts[-1]
    frames = (f1 - f0) & 0xFFFF
    ticks = k1 - k0
    return ticks / (t1 - t0), (frames - ticks) * 60.0 / (t1 - t0)


for n, c in (1, c1), (2, c2):
    r, d = rate(c)
    if r is not None:
        print("rig: console %d: %.2f ticks/s, %.1f dropped frames/min (20 s in to 15 s before the end)" % (n, r, d))

if mode == "rate":
    min_rate = float(__import__("os").environ.get("WAN_MIN_RATE", "59.5"))
    max_drop = float(__import__("os").environ.get("WAN_MAX_DROP", "1"))
    for n, c in (1, c1), (2, c2):
        r, d = rate(c)
        need(r is not None, "console %d: too few STAT lines for a rate" % n)
        if r is not None:
            need(r >= min_rate, "console %d runs %.2f ticks/s (want >= %.2f)" % (n, r, min_rate))
            need(d <= max_drop, "console %d drops %.1f frames/min (want <= %.1f)" % (n, d, max_drop))
        need(c.get("MIS", 0) == 0, "console %d saw a CRC mismatch" % n)
    need(not mism, "the relay saw %d CRC mismatches" % len(mism))
    need(len(common) > 10 and not diff, "the SIM hashes differ at %d of %d ticks" % (len(diff), len(common)))
elif mode == "rig":
    need(c1["final"] and c2["final"], "a console did not finish its run")
    for n, c in (1, c1), (2, c2):
        need(c.get("ACTIVE") == 1 and c.get("DROPPED") == 0, "console %d not active/connected" % n)
        need(c.get("tick", 0) > 3000, "console %d only reached tick %s" % (n, c.get("tick")))
        need(diag(c) == 0, "console %d diag counters nonzero" % n)
        need(c.get("MIS", 0) == 0 and c.get("RSY", 0) == 0, "console %d saw a CRC mismatch/resync" % n)
    need(not mism, "the relay saw %d CRC mismatches" % len(mism))
    need(oks and oks[-1][2] >= 20, "fewer than 20 CRC pairs verified")
    need(len(common) >= 20 and not diff, "the SIM hashes disagree or are too few")
    need({c1.get("ROLE"), c2.get("ROLE")} == {0, 1}, "roles are not host + guest")
elif mode == "full":
    need(c1["final"] and c2["final"], "a console did not finish its run")
    for n, c in (1, c1), (2, c2):
        need(diag(c) == 0, "console %d diag counters nonzero" % n)
        need(c.get("MIS", 0) == 0 and c.get("RSY", 0) == 0, "console %d saw a CRC mismatch/resync" % n)
        need(c.get("DROPPED") == 0, "console %d dropped" % n)
        over = [x for x in c["a1"] if x[1] == "08"]
        need(over, "console %d never reached GAME OVER ($A1=08)" % n)
    need(not mism, "the relay saw %d CRC mismatches" % len(mism))
    need(len(common) >= 10 and not diff, "the SIM hashes disagree or are too few")
    # from the game's init on (the first line is RAM before it ran)
    o1 = [x for x in c1["opt"] if x[1].split()[0] != "00"]
    o2 = [x for x in c2["opt"] if x[1].split()[0] != "00"]
    print("rig: options on console 1: %s" % " | ".join("%s:%s" % x for x in o1))
    need(o1 == o2, "the consoles' option changes differ (tick or value)")
    need(all(x[1].split()[2:] == ["00", "00"] for x in o1), "a droid level other than human")
    need(all(x[1].split()[1] == "02" for x in o1), "the options cursor left the game length")
    need(o1 and o1[-1][1].split()[0] == "01", "the game length is not 1 minute")
    ov1 = [x for x in c1["a1"] if x[1] == "08"]
    ov2 = [x for x in c2["a1"] if x[1] == "08"]
    if ov1 and ov2:
        print("rig: GAME OVER at tick %s, %s / tick %s, %s" % (ov1[0][0], ov1[0][2], ov2[0][0], ov2[0][2]))
        need(ov1[0] == ov2[0], "the consoles disagree on when or how the game ended")
elif mode == "m4":
    need(c2["poke"] is not None, "console 2 never poked")
    need(len(mism) >= 1, "the relay never saw the injected mismatch")
    need(c1.get("RSY", 0) >= 1 and c2.get("RSY", 0) >= 1, "no resync completed on both consoles")
    need(c1.get("DROPPED") == 0 and c2.get("DROPPED") == 0, "a console dropped")
    for n, c in (1, c1), (2, c2):
        need(diag(c) == 0, "console %d diag counters nonzero" % n)
    gate = re.findall(r"GATE=(\w\w)", c1.get("line", ""))
    print("rig: host RS_GATE=%s (1 = pushed at a quiet phase, 2 = at the cap)" % (gate[0] if gate else "?"))
    # Ballblazer redraws its field from the sim every frame: a push mid-play
    # (at the cap) is as good as one at a quiet phase
    need(gate and gate[0] in ("01", "02"), "the host never pushed")
    last_bad = int(mism[-1]) if mism else 0
    after = [t for t in common if t > last_bad + 64]
    need(after and all(c1["sim"][t] == c2["sim"][t] for t in after),
         "the consoles do not agree after the push")
    after_ok = [o for o in oks if o[1] > last_bad]
    need(after_ok, "no CRC pair verified after the push")
elif mode == "peerleft":
    want = "OPPONENT LEFT" if leave == "clean" else "CONNECTION LOST"
    need(c1.get("PSCR") == 1, "console 1 never put up the peer-left screen")
    need(c1.get("WHY") == (1 if leave == "clean" else 0), "console 1 PEER_WHY wrong")
    need(want in c1["screen"], "console 1 does not say %s" % want)
    need("SLIP REJ TMO ERR" in c1["screen"], "console 1 has no diag row")
    print("rig: console 1 screen:\n" + c1["screen"])

if fails:
    for f in fails:
        print("rig: FAIL -- " + f)
    sys.exit(1)
print("rig: PASS (%s%s)" % (mode, "/" + leave if mode == "peerleft" else ""))
