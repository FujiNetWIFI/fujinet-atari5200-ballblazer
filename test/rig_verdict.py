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
            if k in ("GUARD", "LAG"):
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
            "ERR", "MIS", "RSY", "HLD", "STL", "LEAD", "POLL", "A1", "GUARD", "LAG")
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
        need(False, "console %d: %d cart reads came back stale (CARTLAG)" % (n, c["LAG"]))

if mode == "rig":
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
elif mode == "m4":
    need(c2["poke"] is not None, "console 2 never poked")
    need(len(mism) >= 1, "the relay never saw the injected mismatch")
    need(c1.get("RSY", 0) >= 1 and c2.get("RSY", 0) >= 1, "no resync completed on both consoles")
    need(c1.get("DROPPED") == 0 and c2.get("DROPPED") == 0, "a console dropped")
    for n, c in (1, c1), (2, c2):
        need(diag(c) == 0, "console %d diag counters nonzero" % n)
    gate = re.findall(r"GATE=(\w\w)", c1.get("line", ""))
    print("rig: host RS_GATE=%s (1 = pushed at a quiet phase, 2 = at the cap)" % (gate[0] if gate else "?"))
    need(gate and gate[0] == "01", "the host did not push at a quiet phase")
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
