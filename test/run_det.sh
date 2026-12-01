#!/usr/bin/env bash
# run_det.sh -- the determinism gate. Build A (fuzzed inputs, SOLO lockstep)
# against build B (the same, plus 9 dropped logic frames every 64 ticks and
# a random delay of up to most of a frame after every feed, which moves the
# renderer and the DLIs around the logic): every tick's whole-state
# checksum must match over DET_TICKS ticks, and the run must have reached
# real play (serves, a goal) rather than idling on a menu.
#   DET_B=detN DET_EXPECT=fail  the facing fix left out: must diverge
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
TICKS="${DET_TICKS:-12000}"
B="${DET_B:-detB}"
EXPECT="${DET_EXPECT:-pass}"
SECS=$(( TICKS / 12 + 120 ))
for v in detA $B; do
    rm -rf "build/snap/$v"
    DET_TICKS=$TICKS SECS=$SECS SNAPDIR="build/snap/$v" \
        emu/run.sh "build/bb_$v.a52" det > "build/$v.out" 2> "build/$v.err" || true
done
python3 - "$TICKS" "$B" "$EXPECT" <<'PY'
import sys
want = int(sys.argv[1])
def load(p):
    t, end = {}, []
    for line in open(p):
        if line.startswith("T "):
            _, tick, crc = line.split()
            t[int(tick)] = crc
        elif line.startswith("END"):
            end.append(line.strip())
    return t, end
a, ea = load("build/detA.out")
b, eb = load("build/%s.out" % sys.argv[2])
common = sorted(set(a) & set(b))
bad = [k for k in common if a[k] != b[k]]
print("det: A %d ticks, B %d ticks, %d compared" % (len(a), len(b), len(common)))
for line in ea:
    print("det: A " + line)
for line in eb:
    print("det: B " + line)
ok = True
if len(common) < want:
    print("det: FAIL -- only %d ticks compared (want %d)" % (len(common), want)); ok = False
if bad:
    print("det: FAIL -- %d ticks differ, first at tick %d (A %s, B %s)" % (len(bad), bad[0], a[bad[0]], b[bad[0]]))
    ok = False
states = ea[0].split("states ")[-1].split()[0] if ea else ""
for s in ("80", "04"):
    if s not in states.split(","):
        print("det: FAIL -- the run never reached $A1=%s (states %s)" % (s, states)); ok = False
if not any(s in states.split(",") for s in ("10", "20", "50", "60")):
    print("det: FAIL -- no goal in the run (states %s)" % states); ok = False
if sys.argv[3] == "fail":
    if bad and len(common) >= 200:
        print("det-neg: PASS -- without the fix the sims diverge at tick %d, as they must" % bad[0])
        sys.exit(0)
    print("det-neg: FAIL -- the gate cannot see the bug it exists to catch")
    sys.exit(1)
if ok:
    print("det: PASS -- %d ticks, every whole-state checksum equal" % len(common))
sys.exit(0 if ok else 1)
PY
