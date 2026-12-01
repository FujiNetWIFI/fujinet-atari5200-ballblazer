#!/usr/bin/env bash
# run.sh IMAGE [script] -- an Atari 5200 image on the FujiNet cartridge slot of
# the grafted MAME (~/Workspace/mame-a5200, pico/atari-5200/emu/apply.sh).
# Headless when a Lua script is named (emu/<script>.lua), windowed otherwise.
#
# A claimed 32K image boots at power-on in place of CONFIG; anything else (the
# stock 16K) is planned by the cart's own mapper and served directly.
#
#   FUJINET_TCP   fujinet-pc BoIP endpoint (the cart device reads it)
#   SYSTEM        a5200 (4-port BIOS, default) or a5200a (2-port)
#   SECS          -seconds_to_run for scripts (default 600)
#   THROTTLE=1    real time (the two-console rigs); default -nothrottle
#   SNAPDIR       snapshot directory (default build/snap)
#
# MAME must run from its own tree or -autoboot_script is silently ignored,
# so every path is absolute.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
MAME="${MAME:-$HOME/Workspace/mame-a5200}"
ROMS="${ROMS:-$HOME/Workspace/mame/roms}"
IMG="$(realpath "${1:?usage: run.sh IMAGE [script]}")"
SCRIPT="${2:-}"
export BB_EMU="$HERE/emu"
SNAPDIR="$(realpath -m "${SNAPDIR:-$HERE/build/snap}")"
mkdir -p "$SNAPDIR" "$HERE/build/cfg" "$HERE/build/nvram"
args=("${SYSTEM:-a5200}" -rompath "$ROMS" -cartslot fujinet -cart "$IMG"
      -snapshot_directory "$SNAPDIR" -cfg_directory "$HERE/build/cfg"
      -nvram_directory "$HERE/build/nvram" -skip_gameinfo)
if [ -n "$SCRIPT" ]; then
    args+=(-autoboot_script "$HERE/emu/$SCRIPT.lua" -video none -sound none
           -seconds_to_run "${SECS:-600}")
    [ "${THROTTLE:-0}" = 1 ] || args+=(-nothrottle)
else
    args+=(-window -nomax)
fi
cd "$MAME"
exec ./a5200 "${args[@]}"
