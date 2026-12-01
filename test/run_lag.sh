#!/usr/bin/env bash
# run_lag.sh -- the interception proof: START pressed at the same frame on
# SOLO builds with d = 0 and d = 16. The game must answer exactly 16 ticks
# later on the second: every key reaches the sim through the rings, none
# around them. (d is even on purpose: the game reads one controller's
# keypad a tick, alternately, so an odd d moves a key to the other
# controller's tick and it waits one more, as a stock key would.)
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
h=$(SECS=60 emu/run.sh build/bb_lag0.a52 lag 2>/dev/null | grep '^LAG')
l=$(SECS=60 emu/run.sh build/bb_lag.a52 lag 2>/dev/null | grep '^LAG')
echo "lag: d=0  $h"
echo "lag: d=16 $l"
dh=$(echo "$h" | awk '{print $7}')
dl=$(echo "$l" | awk '{print $7}')
if [ -n "$dh" ] && [ -n "$dl" ] && [ $((dl - dh)) -eq 16 ]; then
    echo "lag: PASS -- START answered 16 ticks later through the rings"
else
    echo "lag: FAIL -- expected a 16-tick difference"; exit 1
fi
