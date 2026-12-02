#!/usr/bin/env bash
# run_rig.sh -- the Ballblazer two-player rig, headless and in real time, inside a
# network namespace of its own (unshare -rn): nothing reaches fujinet.online.
#   2 x fujinet-pc-rs232 (isolated copies, BoIP :19971 / :19972)
#   1 x bb-relay (:RIG_PORT, server/c)
#   2 x MAME with the FujiNet cart: console 1 waits in the lobby, console 2
#       auto-joins it; both play fuzz inputs generated per tick in-console
# Console 1's fujinet-pc carries a username appkey (RIGONE) and the Lobby's
# server-URL appkey (key 0x2B); its image's own endpoint is a dead port, so
# it can only get in through the handoff. Console 2 has neither: GUESTnn and
# the build's endpoint.
#
# RIG_MODE=rig       (default) both matched and ticking, zero CRC mismatches
#                    on the relay, the SIM hashes equal tick for tick, the
#                    diagnostic counters all zero
# RIG_MODE=m4        console 2 (the guest) pokes the home score mid-game: the
#                    mismatch must be detected, the host must push at a quiet
#                    phase, and the consoles agree again afterwards
# RIG_MODE=peerleft  console 2 leaves at LEAVE_SECS; LEAVE_MODE=clean kills
#                    its fujinet-pc too (the relay sees the socket close:
#                    "OPPONENT LEFT"), LEAVE_MODE=timeout kills only MAME (the
#                    socket stays up: console 1 must time out, "CONNECTION
#                    LOST"). Console 1 must show the notice and stay frozen.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${BB_NETNS:-}" ]; then
    exec unshare -rn env BB_NETNS=1 "$0" "$@"
fi
ip link set lo up
# RIG_NETEM (e.g. "delay 25ms 4ms distribution normal"): an internet-like
# path between the fujinet-pcs and the relay, each direction. Only the
# relay's port goes through netem: MAME <-> fujinet-pc (the cart link)
# stays instant, as on hardware. Needs sch_netem loaded (sudo modprobe).
if [ -n "${RIG_NETEM:-}" ]; then
    tc qdisc add dev lo root handle 1: prio bands 4
    tc qdisc add dev lo parent 1:4 handle 40: netem ${RIG_NETEM}
    tc filter add dev lo parent 1: protocol ip prio 1 u32 match ip dport "${RIG_PORT:-9898}" 0xffff flowid 1:4
    tc filter add dev lo parent 1: protocol ip prio 1 u32 match ip sport "${RIG_PORT:-9898}" 0xffff flowid 1:4
    echo "rig: netem on the relay's port: ${RIG_NETEM}"
fi
cd "$HERE"
BUILD="$HERE/build"
RIG="${RIG:-$BUILD/rig}"
FNPC_DIST="${FNPC_DIST:-$HOME/Workspace/fujinet-pc-rs232/build/dist}"
RIG_PORT="${RIG_PORT:-9898}"
RIG_MODE="${RIG_MODE:-rig}"
RIG_SECS="${RIG_SECS:-300}"
LEAVE_SECS="${LEAVE_SECS:-60}"
LEAVE_MODE="${LEAVE_MODE:-clean}"
GAME_APPKEY="${GAME_APPKEY:-43}"
IMG1="${IMG1:-$BUILD/bb_rig1.a52}"
IMG2="${IMG2:-$BUILD/bb_rig2.a52}"
DELAY="${DELAY:-10}"
mkdir -p "$RIG"
rm -rf "$RIG"/*.log "$RIG"/*.out "$RIG"/snap1 "$RIG"/snap2

for i in 1 2; do
    if [ ! -x "$RIG/fn$i/fujinet" ]; then
        rm -rf "$RIG/fn$i"
        mkdir -p "$RIG/fn$i"
        cp -r "$FNPC_DIST"/fujinet "$FNPC_DIST"/fnconfig.ini "$FNPC_DIST"/data "$RIG/fn$i/"
        python3 - "$RIG/fn$i/fnconfig.ini" "1997$i" <<'PY'
import re, sys
path, port = sys.argv[1], sys.argv[2]
out, sec = [], ""
for line in open(path).read().splitlines():
    line = line.rstrip("\r")
    m = re.match(r"\[(.*)\]", line)
    if m:
        sec = m.group(1)
    if sec in ("GoogleDrive", "S3", "OneDrive"):
        continue
    if sec == "BOIP" and line.startswith("port="):
        line = "port=" + port
    if sec == "BOIP" and line.startswith("enabled="):
        line = "enabled=1"
    out.append(line)
open(path, "w").write("\n".join(out) + "\n")
PY
    fi
    rm -rf "$RIG/fn$i/SD"
    mkdir -p "$RIG/fn$i/SD/FujiNet"
done
printf 'RIGONE' > "$RIG/fn1/SD/FujiNet/00010100.key"
printf 'TCP://127.0.0.1:%s/' "$RIG_PORT" > "$RIG/fn1/SD/FujiNet/000101$(printf %02x "$GAME_APPKEY").key"

( cd "$RIG/fn1" && exec ./fujinet -c fnconfig.ini -s SD -u http://127.0.0.1:18071 ) > "$RIG/fn1.log" 2>&1 &
FN1=$!
( cd "$RIG/fn2" && exec ./fujinet -c fnconfig.ini -s SD -u http://127.0.0.1:18072 ) > "$RIG/fn2.log" 2>&1 &
FN2=$!
server/c/bb-relay --port "$RIG_PORT" --delay "$DELAY" ${RELAY_ARGS:-} > "$RIG/server.log" 2>&1 &
SRV=$!
C1=; C2=
# SIGKILL all round: neither headless MAME nor fujinet-pc acts on SIGTERM
cleanup() { kill -KILL $C1 $C2 $FN1 $FN2 $SRV 2>/dev/null || true; }
trap cleanup EXIT
for port in 19971 19972 "$RIG_PORT"; do
    for _ in $(seq 40); do ss -ltn | grep -q ":$port " && break; sleep 0.25; done
done
sleep 1

secs2=$RIG_SECS
[ "$RIG_MODE" = peerleft ] && secs2=$((RIG_SECS + 60))
M4ENV=
[ "$RIG_MODE" = m4 ] && M4ENV="M4_AT=${M4_AT:-60}"

# RIG_GUARD=1: the cart guard on both consoles (and CARTLAG=n the slow
# switch model): slower, still faster than real time
GENV1=; GENV2=
if [ "${RIG_GUARD:-0}" = 1 ]; then
    GENV1="GUARD_IMG=$IMG1 GUARD_MAP=${IMG1%.a52}.map"
    GENV2="GUARD_IMG=$IMG2 GUARD_MAP=${IMG2%.a52}.map"
fi
env -u M4_AT $GENV1 PUMPSTAT=1 FEDLOG=${FEDLOG:-0} RIG_LBL=${IMG1%.a52}.lbl THROTTLE=1 FUJINET_TCP=127.0.0.1:19971 RIG_SECS=$RIG_SECS SCREEN_TEXT=1 \
    SNAPDIR="$RIG/snap1" SECS=$((RIG_SECS + 30)) \
    emu/run.sh "$IMG1" rig > "$RIG/c1.out" 2>&1 &
C1=$!
sleep 3
env $M4ENV $GENV2 FEDLOG=${FEDLOG:-0} RIG_LBL=${IMG2%.a52}.lbl THROTTLE=1 FUJINET_TCP=127.0.0.1:19972 RIG_SECS=$secs2 SCREEN_TEXT=1 \
    SNAPDIR="$RIG/snap2" SECS=$((secs2 + 30)) \
    emu/run.sh "$IMG2" rig > "$RIG/c2.out" 2>&1 &
C2=$!

if [ "$RIG_MODE" = peerleft ]; then
    for _ in $(seq 1 120); do grep -q "^MATCH" "$RIG/c1.out" 2>/dev/null && break; sleep 1; done
    sleep "$LEAVE_SECS"
    echo "rig: console 2 leaves ($LEAVE_MODE)"
    kill -KILL $C2 2>/dev/null || true
    [ "$LEAVE_MODE" = clean ] && kill -KILL $FN2 2>/dev/null || true
fi
wait $C1 || true
wait $C2 2>/dev/null || true

python3 test/rig_verdict.py "$RIG" "$RIG_MODE" "$LEAVE_MODE"
