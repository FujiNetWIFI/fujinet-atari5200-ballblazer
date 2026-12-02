#!/usr/bin/env bash
# play_local.sh -- two playable consoles side by side on this machine: two
# fujinet-pc copies (BoIP :19991 / :19992), the relay on :RIG_PORT (no Lobby
# registration), and two MAME windows running build/bb_play.a52 (the
# build, endpoint 127.0.0.1:RIG_PORT). Console 1 is PLAYERA, console 2
# PLAYERB: wait in one, pick the other's name and press fire in the other.
# MAME's controls: the stick on the arrow keys, fire Left Ctrl, top button
# Left Alt, the keypad on the numeric pad (Enter = #, + = *), F2 pause, F3
# reset; each window takes input only while it has focus.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
RIG="$HERE/build/play"
FNPC_DIST="${FNPC_DIST:-$HOME/Workspace/fujinet-pc-rs232/build/dist}"
RIG_PORT="${RIG_PORT:-9898}"
mkdir -p "$RIG"
for i in 1 2; do
    if [ ! -x "$RIG/fn$i/fujinet" ]; then
        rm -rf "$RIG/fn$i"
        mkdir -p "$RIG/fn$i"
        cp -r "$FNPC_DIST"/fujinet "$FNPC_DIST"/fnconfig.ini "$FNPC_DIST"/data "$RIG/fn$i/"
        python3 - "$RIG/fn$i/fnconfig.ini" "1999$i" <<'PY'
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
printf 'PLAYERA' > "$RIG/fn1/SD/FujiNet/00010100.key"
printf 'PLAYERB' > "$RIG/fn2/SD/FujiNet/00010100.key"

pids=()
cleanup() { kill -KILL "${pids[@]}" 2>/dev/null || true; }
trap cleanup EXIT
( cd "$RIG/fn1" && exec ./fujinet -c fnconfig.ini -s SD -u http://127.0.0.1:18093 ) > "$RIG/fn1.log" 2>&1 &
pids+=($!)
( cd "$RIG/fn2" && exec ./fujinet -c fnconfig.ini -s SD -u http://127.0.0.1:18094 ) > "$RIG/fn2.log" 2>&1 &
pids+=($!)
server/c/bb-relay --port "$RIG_PORT" > "$RIG/server.log" 2>&1 &
pids+=($!)
sleep 2
FUJINET_TCP=127.0.0.1:19991 emu/run.sh build/bb_play.a52 > "$RIG/c1.log" 2>&1 &
pids+=($!)
FUJINET_TCP=127.0.0.1:19992 emu/run.sh build/bb_play.a52 > "$RIG/c2.log" 2>&1 &
c2=$!
pids+=($c2)
echo "play: two consoles up; close both windows (or ^C) to stop. Relay log: $RIG/server.log"
wait $c2 || true
