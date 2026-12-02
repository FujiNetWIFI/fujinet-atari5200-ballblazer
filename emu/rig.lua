-- rig.lua -- one console of the two-player rig. Prints the STAT block every
-- STAT_EVERY seconds and once more as FINAL, and every SIM_EVERY ticks a
-- hash of the sim state taken as the gate feeds that tick ("SIM tick
-- hash"): the two consoles' lists must agree tick for tick. Carries the
-- cart guard (emu/guard.lua) and, with CARTLAG set, the slow-switch model.
--   RIG_SECS     run length (emulated seconds)
--   M4_AT        if set: this many seconds into the match, poke M4_ADDR :=
--                M4_VAL (a desync, for make m4)
--   SHOT_TICKS   if set: a snapshot shotNNNNN.png when the gate feeds each
--                of these ticks (comma list), for the README
--   SCREEN_TEXT  1 = print our own text screen at the end
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local G = os.getenv("GUARD_IMG") and dofile(os.getenv("BB_EMU") .. "/guard.lua") or nil
local L = os.getenv("CARTLAG") and dofile(os.getenv("BB_EMU") .. "/cartlag.lua") or nil
local P = os.getenv("PUMPSTAT") and dofile(os.getenv("BB_EMU") .. "/pumpstat.lua") or nil
local STAT = 0x021C
local secs = tonumber(os.getenv("RIG_SECS") or "90")
local every = tonumber(os.getenv("STAT_EVERY") or "10")
local sim_every = tonumber(os.getenv("SIM_EVERY") or "128")
local m4_at = tonumber(os.getenv("M4_AT") or "-1")
local m4_addr = tonumber(os.getenv("M4_ADDR") or "0x23DC")
local m4_val = tonumber(os.getenv("M4_VAL") or "0x07")
local text = os.getenv("SCREEN_TEXT") == "1"
local shots = {}
for t in (os.getenv("SHOT_TICKS") or ""):gmatch("%d+") do shots[tonumber(t)] = true end
local NAMES = { "ACTIVE", "ROLE", "DROPPED", "WHY", "PSCR", "TLO", "THI", "SLIP",
  "REJ", "TMO", "ERR", "HOLD", "PEND", "LEAD", "STL", "RSY", "HLD", "GATE",
  "WAITED", "DELAY", "WMLO", "WMHI", "CRCLO", "CRCHI", "MIS", "MODE", "SES",
  "POLL" }
-- the sim's regions, from the CRC's own table
local REGIONS = {}
for line in io.lines(os.getenv("BB_EMU") .. "/../src/gen/simcells.inc") do
  local a, n = line:match("%.word%s+%$(%x+),%s*(%d+)")
  if a then REGIONS[#REGIONS + 1] = { tonumber(a, 16), tonumber(n) } end
end
local shot_ses = os.getenv("SHOT_SES") == "1"
local ses_last, ses_at = -1, 0
local frame, started, poked = 0, nil, false
local last_a1 = -1

local LBL = {}
if os.getenv("RIG_LBL") then
  for line in io.lines(os.getenv("RIG_LBL")) do
    local a, n = line:match("^al%s+(%x+)%s+%.(%S+)")
    if n then LBL[n] = tonumber(a, 16) end
  end
end

local function simhash()
  local h = 2166136261
  for _, r in ipairs(REGIONS) do
    for a = r[1], r[1] + r[2] - 1 do
      h = ((h ~ A.rd(a)) * 16777619) & 0xFFFFFFFF
    end
  end
  return h
end

-- FEDLOG=1 (with RIG_LBL): the records fed at every tick, and TRACE
-- builds' whole-state checksum, for chasing a desync to its first tick
local SEATREC
if os.getenv("FEDLOG") == "1" then
  SEATREC = LBL.SEATREC
  -- the pump: every READ's bytes (when NGOT is written), every INPUT it
  -- stores (when RMT_WM_LO is written, last)
  _G.__ngot = A.prog:install_write_tap(LBL.NGOT, LBL.NGOT, "ngot", function(off, data)
    if A.rd(STAT + 0x19) ~= 1 or A.rd(LBL.NET_ACTIVE) ~= 1 then return end
    local t = {}
    for i = 0, data - 1 do t[#t + 1] = string.format("%02X", A.rd(0xB000 + i)) end
    print(string.format("RD f%d n%d wr%d rd%d %s", A.frame(), data, A.rd(LBL.RX_WR), A.rd(LBL.RX_RD),
      table.concat(t, "")))
  end)
  _G.__psk = A.prog:install_write_tap(LBL.PSKIP, LBL.PSKIP, "psk", function(off, data)
    if data ~= 0 then
      print(string.format("PSKIP := %02X pc=%04X f%d rd%d wr%d", data, A.cpu.state["CURPC"].value,
        A.frame(), A.rd(LBL.RX_RD), A.rd(LBL.RX_WR)))
    end
  end)
  _G.__wm = A.prog:install_write_tap(LBL.RMT_WM_LO, LBL.RMT_WM_LO, "wm", function(off, data)
    if A.rd(STAT + 0x19) ~= 1 then return end
    local t = {}
    for i = 0, 7 do t[#t + 1] = string.format("%02X", A.rd(LBL.FRMBUF + i)) end
    print(string.format("RX f%d %s", A.frame(), table.concat(t, "")))
  end)
  -- every capture: the tick it is for and the record, when CAP_DONE := 1
  _G.__cap = A.prog:install_write_tap(LBL.CAP_DONE, LBL.CAP_DONE, "cap", function(off, data)
    if data == 1 and A.rd(STAT + 0x19) == 1 then
      local cap = A.rd(LBL.CAP_LO) + 256 * A.rd(LBL.CAP_HI)
      local slot = LBL.LOC_RING + (cap % 16) * 3
      print(string.format("CAP %d %02X%02X%02X T=%d", cap, A.rd(slot), A.rd(slot + 1), A.rd(slot + 2),
        A.rd(STAT + 5) + 256 * A.rd(STAT + 6)))
    end
  end)
end
-- DROPLOG=1: every VBI after which no gate ran (a logic frame that never
-- started: the game's own overrun path, not the lockstep's), with the
-- tick's phase and the pump's state, to find whose work pushed it out
if os.getenv("DROPLOG") == "1" then
  local last_gate, last_frames = nil, nil
  _G.__drop = A.prog:install_write_tap(STAT + 0x20, STAT + 0x20, "droplog", function(off, data)
    if data == last_frames then return end   -- INC's dummy write of the old value
    last_frames = data
    local g = A.rd(STAT + 0x26)
    if last_gate ~= nil and g == last_gate and A.rd(STAT) == 1 and A.rd(STAT + 0x19) == 1 then
      local t = A.rd(STAT + 5) + 256 * A.rd(STAT + 6)
      print(string.format("NGDROP f%d tick=%d m64=%d m128=%d pump=%d", A.frame(), t, t % 64, t % 128,
        A.rd(STAT + 0x28)))
    end
    last_gate = g
  end)
  -- and every logic frame's length, VBI body ($4CC1) to the logic's end
  -- ($4E2E), in CPU cycles, by the tick it fed: a frame is 29,868
  local t0, CLK = nil, 1789772.5
  local function now() return manager.machine.time:as_double() end
  local tg = nil
  _G.__lt0 = A.prog:install_read_tap(0x4CC1, 0x4CC1, "lt0", function() t0 = now(); tg = nil end)
  _G.__ltg = A.prog:install_read_tap(0x4CDB, 0x4CDB, "ltg", function() tg = now() end)  -- the gate's return
  _G.__lt1 = A.prog:install_read_tap(0x4E2E, 0x4E2E, "lt1", function()
    if t0 and tg and A.rd(STAT) == 1 and A.rd(STAT + 0x19) == 1 then
      local fed = A.rd(STAT + 0x22) + 256 * A.rd(STAT + 0x23)
      print(string.format("LT %d %d %d", fed, math.floor((now() - t0) * CLK), math.floor((tg - t0) * CLK)))
    end
    t0 = nil
  end)
end
-- the gate writes FED_LO then FED_HI once it has fed a tick
_G.__fed = A.prog:install_write_tap(STAT + 0x23, STAT + 0x23, "fed", function(off, data)
  local tick = A.rd(STAT + 0x22) | (data << 8)
  if SEATREC then
    local r = {}
    for i = 0, 5 do r[#r + 1] = string.format("%02X", A.rd(SEATREC + i)) end
    print(string.format("FED %d %s TR %02X%02X/%d C4=%02X", tick, table.concat(r, ""),
      A.rd(STAT + 0x1D), A.rd(STAT + 0x1C), A.rd(STAT + 0x1E) + 256 * A.rd(STAT + 0x1F), A.rd(0xC4)))
  end
  if A.rd(STAT + 0x19) == 1 and sim_every > 0 and tick % sim_every == 0 then
    print(string.format("SIM %d %08X", tick, simhash()))
    if os.getenv("SIM_DUMP") then         -- the cells themselves, to find a difference
      local t = {}
      for _, r in ipairs(REGIONS) do
        for a = r[1], r[1] + r[2] - 1 do t[#t + 1] = string.format("%02X", A.rd(a)) end
      end
      print(string.format("SIMD %d %s", tick, table.concat(t)))
    end
  end
  if shots[tick] then
    shots[tick] = nil
    manager.machine.screens[":screen"]:snapshot(string.format("shot%05d.png", tick))
  end
end)

local function stat(tag)
  local t = {}
  for i, n in ipairs(NAMES) do
    t[#t + 1] = string.format("%s=%02X", n, A.rd(STAT + i - 1))
  end
  local tick = A.rd(STAT + 5) + 256 * A.rd(STAT + 6)
  print(string.format("%s t=%.1f tick=%d NFR=%d %s A1=%02X SCORE=%d-%d GUARD=%d LAG=%d ALAG=%d SPLOW=%03X", tag,
    A.now(), tick, A.rd(STAT + 0x20) + 256 * A.rd(STAT + 0x21), table.concat(t, " "), A.rd(0xA1),
    A.rd(0x23DC), A.rd(0x33DC),
    G and G.count() or -1, L and L.lagged() or -1, L and L.antic() or -1, G and G.splow() or 0))
end

local function screen()
  for r = 0, 23 do
    local s = A.text(0x1000 + r * 40, 40)
    if #s > 0 then print(string.format("SCR %2d %s", r, s)) end
  end
end

A.every_frame(function()
  frame = frame + 1
  if shot_ses then
    local ses = A.rd(STAT + 0x1A)
    if ses ~= ses_last then ses_last, ses_at = ses, frame end
    if (ses == 3 and frame - ses_at == 150) or (ses == 4 and frame - ses_at == 40) then
      manager.machine.screens[":screen"]:snapshot(string.format("session%d.png", ses))
    end
  end
  if not started and A.rd(STAT + 0x19) == 1 and A.rd(STAT + 0x1A) == 5 then
    started = frame
    print(string.format("MATCH t=%.1f role=%d delay=%d", A.now(), A.rd(STAT + 1), A.rd(STAT + 0x13)))
  end
  if started then
    local o = string.format("%02X %02X %02X %02X", A.rd(0x12D9), A.rd(0x12D7), A.rd(0x23DE), A.rd(0x33DE))
    if o ~= _G.__lasto then
      _G.__lasto = o
      print(string.format("OPT tick %d min/cur/droid0/droid1 %s", A.rd(STAT + 5) + 256 * A.rd(STAT + 6), o))
    end
    local a1 = A.rd(0xA1)
    if a1 ~= last_a1 then
      last_a1 = a1
      print(string.format("A1 tick %d %02X score %d-%d", A.rd(STAT + 5) + 256 * A.rd(STAT + 6),
        a1, A.rd(0x23DC), A.rd(0x33DC)))
    end
  end
  if started and m4_at >= 0 and not poked and frame - started >= m4_at * 60 then
    poked = true
    A.wr(m4_addr, m4_val)
    print(string.format("POKE $%04X := $%02X at tick %d", m4_addr, m4_val,
      A.rd(STAT + 5) + 256 * A.rd(STAT + 6)))
  end
  if every > 0 and frame % (every * 60) == 0 then stat("STAT") end
  if frame >= secs * 60 then
    A.snap()
    stat("FINAL")
    if P then P.report() end
    if text then screen() end
    A.exit()
  end
end)
